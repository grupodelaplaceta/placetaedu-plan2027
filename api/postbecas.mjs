// PostBecas (solo administracion con segundo factor y PlacetaID vinculado). Reglas de dinero: las aplica Placeta One.
//   GET  /api/postbecas  fondos abiertos y matriculas superadas de Placeta Joven
//   POST /api/postbecas  { matricula, fondo, importe }: inscribe o amplia a la persona y emite ese importe
import { configurado, json, rpc, sitio } from './_lib/auth/comun.mjs';
import { mfaConfigurado } from './_lib/auth/totp.mjs';
import { UUID, abre, clavePostbecas, llama, sesionDe, urlOne } from './_lib/placeta/comun.mjs';

const dosDecimales = (n) => Math.round(n * 100) / 100;
class Rechazo extends Error {}

async function banco(env, fetchImpl, ruta, opciones = {}) {
  const r = await llama(fetchImpl, `${urlOne(env)}/api/v1/bk/postbecas${ruta}`, { ...opciones, headers: { 'x-api-key': clavePostbecas(env), ...opciones.headers } });
  if (r.ok) return r.datos;
  // 429 y 5xx son dudosos (se repite igual); el resto es un rechazo seguro del banco.
  const mensaje = `${r.status} ${String(r.datos?.error || '').slice(0, 200)}`;
  if (r.status >= 400 && r.status < 500 && r.status !== 429 && r.status !== 408) throw new Rechazo(mensaje);
  throw new Error(mensaje);
}
async function buscaBeneficiario(env, fetchImpl, fondo, dip) {
  for (let desde = 0; desde < 20000; desde += 500) {
    const lista = (await banco(env, fetchImpl, `/${fondo}/beneficiarios?limite=500&desde=${desde}`)).beneficiarios || [];
    const b = lista.find((x) => x.dip === dip);
    if (b || lista.length < 500) return b || null;
  }
  throw new Error('Demasiados beneficiarios');
}

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch) {
  if (!['GET', 'POST'].includes(request.method)) return json({ error: 'method_not_allowed' }, 405);
  if (!configurado(env) || !mfaConfigurado(env) || !clavePostbecas(env) || !urlOne(env)) return json({ error: 'not_configured' }, 503);
  const hash = sesionDe(request, env);
  if (!hash) return json({ error: 'sin_sesion' }, 401);
  if (request.method === 'POST' && request.headers.get('origin') !== sitio(env)) return json({ error: 'forbidden' }, 403);
  try {
    if (request.method === 'GET') {
      const pendientes = await rpc(env, 'postbeca_list', { hash }, fetchImpl);   // exige administracion antes de consultar el banco
      const fondos = ((await banco(env, fetchImpl, '')).fondos || []).filter((f) => f.estado === 'abierto')
        .map(({ id, nombre, curso, administracion, minimo, maximo, disponible_para_asignar }) => ({ id, nombre, curso, administracion, minimo, maximo, disponible: disponible_para_asignar }));
      return json({ fondos, pendientes });
    }
    const d = await request.json().catch(() => null), importe = d?.importe;
    if (!UUID.test(d?.matricula) || !UUID.test(d?.fondo) || typeof importe !== 'number' || !(importe > 0 && importe < 1e9) || dosDecimales(importe) !== importe) return json({ error: 'peticion_no_valida' }, 400);
    const [p] = (await rpc(env, 'postbeca_claim', { hash, eid: d.matricula, nuevo_fondo: d.fondo, nuevo_importe: importe }, fetchImpl)) || [];
    const marca = (nuevo_estado, objetivo, beneficiario, texto) => rpc(env, 'postbeca_update', { hash, eid: d.matricula, nuevo_estado, nuevo_objetivo: objetivo, nuevo_beneficiario: beneficiario, texto }, fetchImpl);
    try {
      let ben = await buscaBeneficiario(env, fetchImpl, d.fondo, p.dip);
      // El total asignado se fija y se guarda ANTES de pedirlo: repetir nunca suma dos veces.
      const objetivo = p.objetivo != null ? Number(p.objetivo)
        : dosDecimales(Math.max(ben?.estado === 'inscrito' ? Number(ben.asignado) : 0, Number(ben?.emitido || 0) + importe));
      if (p.objetivo == null) await marca('procesando', objetivo, ben?.id || null, null);
      if (!ben || ben.estado !== 'inscrito') {
        ben = (await banco(env, fetchImpl, `/${d.fondo}/beneficiarios`, { method: 'POST', body: { dip: p.dip, iban: abre(p.iban_enc, p.user_id, 'iban', env), importe: objetivo, referencia: 'PlacetaEDU', dip_actor: p.actor_dip } })).beneficiario;
      } else if (Number(ben.asignado) < objetivo) {
        await banco(env, fetchImpl, `/${d.fondo}/beneficiarios/${ben.id}`, { method: 'PATCH', body: { importe: objetivo, motivo: 'Curso superado en PlacetaEDU', dip_actor: p.actor_dip } });
      }
      if (!UUID.test(ben?.id)) throw new Error('Respuesta sin beneficiario');
      await banco(env, fetchImpl, `/${d.fondo}/beneficiarios/${ben.id}/emitir`, { method: 'POST', headers: { 'Idempotency-Key': `pedu-${d.matricula}-${p.intento}` }, body: { importe, dip_actor: p.actor_dip } });
      await marca('emitida', objetivo, ben.id, null);
      return json({ ok: true });
    } catch (e) {
      const seguro = e instanceof Rechazo;
      await marca(seguro ? 'rechazada' : 'procesando', null, null, e.message).catch(() => {});
      console.error(`postbecas: ${String(e.message).slice(0, 200)}`);
      return json(seguro ? { error: 'rechazada', detalle: e.message } : { error: 'sin_confirmar' }, seguro ? 422 : 502);
    }
  } catch (e) {
    const m = String(e.message);
    console.error(`postbecas: ${m.slice(0, 200)}`);
    if (/ 42501 /.test(m)) return json({ error: 'forbidden', detalle: m.split(' 42501 ')[1] }, 403);
    if (/ P000[12] /.test(m)) return json({ error: 'rechazada', detalle: m.split(/ P000[12] /)[1] }, 422);
    return json({ error: 'fallo_interno' }, 500);
  }
}
export const GET = (r) => handle(r);
export const POST = (r) => handle(r);
