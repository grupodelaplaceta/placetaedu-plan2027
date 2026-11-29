// POST /api/auth/mfa: segundo factor para administracion. Solo desde el propio sitio y con sesion abierta.
//   { "accion": "iniciar" }                       genera la clave (si aun no hay una confirmada)
//   { "accion": "verificar", "codigo": "123456" } valida el codigo y eleva la sesion durante 1 hora
import { randomBytes } from 'node:crypto';
import { configurado, json, leeCookie, rpc, sha256, sitio } from '../_lib/auth/comun.mjs';
import { base32, cifra, comprueba, descifra, mfaConfigurado } from '../_lib/auth/totp.mjs';

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch, ahora = Date.now) {
  if (request.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
  if (!configurado(env) || !mfaConfigurado(env)) return json({ error: 'not_configured' }, 503);
  const site = sitio(env), token = leeCookie(request, site, 'pe_sesion');
  if (request.headers.get('origin') !== site) return json({ error: 'forbidden' }, 403);
  if (!/^[A-Za-z0-9_-]{43}$/.test(token)) return json({ error: 'sin_sesion' }, 401);
  const d = await request.json().catch(() => null), hash = sha256(token);
  if (!d || !['iniciar', 'verificar'].includes(d.accion)) return json({ error: 'peticion_no_valida' }, 400);
  try {
    const [persona] = (await rpc(env, 'auth_session', { hash }, fetchImpl)) || [];
    if (!persona) return json({ error: 'sin_sesion' }, 401);
    if (d.accion === 'iniciar') {
      const secreto = randomBytes(20);
      if (!(await rpc(env, 'auth_mfa_start', { hash, secreto: cifra(secreto, persona.user_id, env) }, fetchImpl))) return json({ configurado: true });
      return json({ configurado: false, clave: base32(secreto), enlace: `otpauth://totp/PlacetaEDU:${encodeURIComponent(persona.email || 'admin')}?secret=${base32(secreto)}&issuer=PlacetaEDU` });
    }
    const [m] = (await rpc(env, 'auth_mfa_attempt', { hash }, fetchImpl)) || [];
    if (!m) return json({ error: 'sin_configurar' }, 400);
    if (m.locked) return json({ error: 'bloqueado' }, 429);
    const paso = comprueba(descifra(m.secret_enc, persona.user_id, env), d.codigo, Number(m.last_step), ahora());
    if (paso === null || !(await rpc(env, 'auth_mfa_success', { hash, step: paso }, fetchImpl))) return json({ error: 'codigo_incorrecto' }, 400);
    return json({ ok: true });
  } catch (e) {
    console.error(`mfa: ${String(e.message).slice(0, 300)}`);
    return json({ error: / 42501 /.test(e.message) ? 'forbidden' : 'fallo_interno' }, / 42501 /.test(e.message) ? 403 : 500);
  }
}
export const POST = (r) => handle(r);
