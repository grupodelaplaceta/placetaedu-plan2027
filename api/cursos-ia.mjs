// Cursos con IA (administracion con segundo factor, o instructores). Todo termina en BORRADOR: una persona lo revisa y lo publica.
//   GET  /api/cursos-ia                         estado y instrucciones para usarlas con cualquier IA
//   POST { accion: 'generar', prompt, opciones } la IA redacta el curso; se valida y se devuelve para revisarlo (no se guarda)
//   POST { accion: 'validar', curso }            comprueba un curso pegado a mano (sin IA) y lo devuelve limpio
//   POST { accion: 'guardar', curso, origen }    se valida de nuevo y se crea el borrador de forma atomica
import { createHash, randomBytes } from 'node:crypto';
import { configurado, json, rpc, sitio } from './_lib/auth/comun.mjs';
import { mfaConfigurado } from './_lib/auth/totp.mjs';
import { sesionDe } from './_lib/placeta/comun.mjs';
import { INSTRUCCIONES, OPCIONES, mensajeUsuario } from './_lib/cursos/prompt.mjs';
import { aGuardar, validaCurso } from './_lib/cursos/esquema.mjs';

const MODELO = /^[a-z0-9.-]{3,40}$/;

async function pideIa(env, fetchImpl, modelo, tokens, mensajes) {
  const r = await fetchImpl('https://api.anthropic.com/v1/messages', { method: 'POST', signal: AbortSignal.timeout(250_000),
    headers: { 'x-api-key': env.ANTHROPIC_API_KEY, 'anthropic-version': '2023-06-01', 'content-type': 'application/json' },
    body: JSON.stringify({ model: modelo, max_tokens: tokens, system: INSTRUCCIONES, messages: mensajes }) });
  const d = await r.json().catch(() => ({}));
  if (!r.ok) throw Object.assign(new Error(`ia ${r.status} ${String(d?.error?.type || '').slice(0, 60)}`), { ia: true });
  if (d.stop_reason === 'max_tokens') throw Object.assign(new Error('ia_truncada'), { ia: true });
  const t = (d.content || []).filter((b) => b.type === 'text').map((b) => b.text).join('');
  return t;
}
export function extraeJson(t) {
  const i = t.indexOf('{'), j = t.lastIndexOf('}');
  if (i < 0 || j <= i) return null;
  try { return JSON.parse(t.slice(i, j + 1)); } catch { return null; }
}

// La IA se corrige una vez con los errores del validador; si aun asi falla, se devuelve el fallo sin guardar nada.
export async function generaCurso(env, fetchImpl, prompt, opciones) {
  const t = OPCIONES.tamano[opciones.tamano] || OPCIONES.tamano.completo, modelo = env.CURSOS_IA_MODELO && MODELO.test(env.CURSOS_IA_MODELO) && opciones.tamano !== 'rapido' ? env.CURSOS_IA_MODELO : t.modelo;
  const mensajes = [{ role: 'user', content: mensajeUsuario(prompt, opciones) }];
  let errores = [];
  for (let intento = 0; intento < 2; intento++) {
    const texto = await pideIa(env, fetchImpl, modelo, t.tokens, mensajes), v = validaCurso(extraeJson(texto));
    if (v.ok) return { curso: v.curso, modelo, reintentos: intento };
    errores = v.errores;
    mensajes.push({ role: 'assistant', content: texto.slice(0, 60000) }, { role: 'user', content: `El JSON no es válido: ${errores.join('; ')}. Devuelve el objeto JSON completo corregido, sin texto adicional.` });
  }
  throw Object.assign(new Error('ia_invalida'), { errores });
}

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch) {
  if (!['GET', 'POST'].includes(request.method)) return json({ error: 'method_not_allowed' }, 405);
  if (!configurado(env) || !mfaConfigurado(env)) return json({ error: 'not_configured' }, 503);
  const hash = sesionDe(request, env);
  if (!hash) return json({ error: 'sin_sesion' }, 401);
  if (request.method === 'POST' && request.headers.get('origin') !== sitio(env)) return json({ error: 'forbidden' }, 403);
  try {
    if (!(await rpc(env, 'curso_ia_actor', { hash }, fetchImpl))) return json({ error: 'forbidden' }, 403);   // administracion con MFA o instructor
    if (request.method === 'GET') return json({ ia: !!env.ANTHROPIC_API_KEY, instrucciones: INSTRUCCIONES, opciones: { nivel: OPCIONES.nivel, idioma: Object.keys(OPCIONES.idioma), tamano: Object.keys(OPCIONES.tamano) } });
    const d = await request.json().catch(() => null);
    if (!d || typeof d !== 'object') return json({ error: 'cuerpo_no_valido' }, 400);

    if (d.accion === 'generar') {
      if (!env.ANTHROPIC_API_KEY) return json({ error: 'ia_no_configurada' }, 503);
      const prompt = typeof d.prompt === 'string' ? d.prompt.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F]/g, '').trim() : '';
      if (prompt.length < 10 || prompt.length > 4000) return json({ error: 'prompt_no_valido' }, 400);
      const o = d.opciones && typeof d.opciones === 'object' ? d.opciones : {};
      const opciones = { nivel: o.nivel, idioma: o.idioma, tamano: o.tamano === 'rapido' ? 'rapido' : 'completo', modulos: Number.isInteger(o.modulos) ? o.modulos : undefined,
        laboratorios: o.laboratorios !== false, multimedia: o.multimedia !== false, examen: o.examen !== false };
      await rpc(env, 'curso_ia_cuota', { hash }, fetchImpl);   // limite diario por persona
      const r = await generaCurso(env, fetchImpl, prompt, opciones);
      return json({ curso: r.curso, modelo: r.modelo, prompt_sha256: createHash('sha256').update(prompt).digest('hex') });
    }

    if (d.accion === 'validar') {   // curso pegado a mano (de cualquier otra IA): se comprueba sin guardar
      const v = validaCurso(d.curso);
      return v.ok ? json({ curso: v.curso }) : json({ error: 'curso_no_valido', errores: v.errores }, 422);
    }

    if (d.accion === 'guardar') {
      const v = validaCurso(d.curso);
      if (!v.ok) return json({ error: 'curso_no_valido', errores: v.errores }, 422);
      const o = d.origen && typeof d.origen === 'object' ? d.origen : {};
      const origen = { tipo: o.tipo === 'pegado' ? 'pegado' : 'ia', ...(MODELO.test(o.modelo || '') ? { modelo: o.modelo } : {}), ...(/^[0-9a-f]{64}$/.test(o.prompt_sha256 || '') ? { prompt_sha256: o.prompt_sha256 } : {}) };
      const id = await rpc(env, 'curso_ia_guarda', { hash, spec: aGuardar(v.curso, randomBytes(3).toString('hex'), origen) }, fetchImpl);
      return json({ id, estado: 'borrador' }, 201);
    }
    return json({ error: 'accion_no_valida' }, 400);
  } catch (e) {
    if (/ P0001 /.test(e.message)) return json({ error: 'rechazada', detalle: e.message.split(/ P0001 /)[1] }, 429);
    if (/ 42501 /.test(e.message)) return json({ error: 'forbidden' }, 403);
    if (e.errores) return json({ error: 'ia_invalida', errores: e.errores }, 502);
    console.error('cursos-ia:', String(e.message).slice(0, 200));
    return json({ error: e.ia ? (e.message === 'ia_truncada' ? 'ia_truncada' : 'ia_no_disponible') : 'fallo_interno' }, e.ia ? 502 : 500);
  }
}
export const GET = (r) => handle(r);
export const POST = (r) => handle(r);
