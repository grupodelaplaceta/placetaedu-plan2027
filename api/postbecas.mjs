// PostBecas (solo administracion con segundo factor). Reglas de dinero: las aplica Placeta One.
// Ante el banco firma siempre RESPONSABLE_DIP; quien pulsa queda registrado en PlacetaEDU.
//   GET  /api/postbecas  fondos abiertos y matriculas superadas de Placeta Joven
//   POST /api/postbecas  { accion: 'asignar', matricula }       inscribe o amplia a la persona en el fondo del curso (no paga)
//   POST /api/postbecas  { matricula, fondo, importe }          emite ese importe a quien ya lo tiene asignado (fondos de pago manual;
//                                                               los de «al asignar» pagan en el primer paso)
import { configurado, json, rpc, sitio } from './_lib/auth/comun.mjs';
import { mfaConfigurado } from './_lib/auth/totp.mjs';
import { UUID, abre, clavePostbecas, llama, responsable, sesionDe, urlOne } from './_lib/placeta/comun.mjs';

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

// Si el banco rechaza queda «rechazada»; si la respuesta es dudosa queda como estaba para repetir.
async function conBanco(marca, dudoso, tarea) {
  try { await tarea(); return json({ ok: true }); } catch (e) {
    const seguro = e instanceof Rechazo;
    await marca(seguro ? 'rechazada' : dudoso, null, e.message).catch(() => {});
    console.error(`postbecas: ${String(e.message).slice(0, 200)}`);
    return json(seguro ? { error: 'rechazada', detalle: e.message } : { error: 'sin_confirmar' }, seguro ? 422 : 502);
  }
}
function noEsResponsable(dip, env) {
  if (dip === responsable(env)) throw new Rechazo('La persona responsable no puede cobrar una PostBeca');
}
// Paso 1: asignar. Se pide siempre el total que debe tener en el fondo, asi repetir no suma.
// `quien` elige las funciones de la base: la sesion de administracion o la liquidacion de los viernes.
export async function asigna(env, fetchImpl, eid, quien) {
  const [p] = (await quien.reserva()) || [];
  let modo = 'manual';
  const marca = (nuevo_estado, nuevo_beneficiario, texto) => quien.marca({ eid, nuevo_estado, nuevo_beneficiario, texto, modo });
  return conBanco(marca, 'pendiente', async () => {
    noEsResponsable(p.dip, env);
    const total = Number(p.total);
    // Como paga el fondo: si no se puede saber, no se asigna (podria pagar sin quedar anotado).
    const fondo = (await fondos(env, fetchImpl)).find((f) => f.id === p.fondo);
    if (!fondo) throw new Rechazo('El fondo no está disponible en Placeta One');
    modo = ['al_asignar', 'en_fecha'].includes(fondo.pago) ? fondo.pago : 'manual';
    let ben = await buscaBeneficiario(env, fetchImpl, p.fondo, p.dip);
    if (ben?.estado !== 'inscrito') {
      ben = (await banco(env, fetchImpl, `/${p.fondo}/beneficiarios`, { method: 'POST', body: { dip: p.dip, iban: abre(p.iban_enc, p.user_id, 'iban', env), importe: total, referencia: 'PlacetaEDU', dip_actor: responsable(env) } })).beneficiario;
    } else if (Number(ben.asignado) < total) {
      await banco(env, fetchImpl, `/${p.fondo}/beneficiarios/${ben.id}`, { method: 'PATCH', body: { importe: total, motivo: 'Cursos en PlacetaEDU', dip_actor: responsable(env) } });
    }
    if (!UUID.test(ben?.id)) throw new Error('Respuesta sin beneficiario');
    await marca('asignada', ben.id, null);
  });
}
export const fondos = async (env, fetchImpl) => (await banco(env, fetchImpl, '')).fondos || [];

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch) {
  if (!['GET', 'POST'].includes(request.method)) return json({ error: 'method_not_allowed' }, 405);
  if (!configurado(env) || !mfaConfigurado(env) || !clavePostbecas(env) || !urlOne(env) || !responsable(env)) return json({ error: 'not_configured' }, 503);
  const hash = sesionDe(request, env);
  if (!hash) return json({ error: 'sin_sesion' }, 401);
  if (request.method === 'POST' && request.headers.get('origin') !== sitio(env)) return json({ error: 'forbidden' }, 403);
  try {
    if (request.method === 'GET') {
      const pendientes = await rpc(env, 'postbeca_list', { hash }, fetchImpl);   // exige administracion antes de consultar el banco
      const [auto] = (await rpc(env, 'postbeca_auto_state', { hash }, fetchImpl).catch(() => null)) || [];
      const abiertos = (await fondos(env, fetchImpl)).filter((f) => f.estado === 'abierto')
        .map(({ id, nombre, curso, administracion, minimo, maximo, pago, disponible_para_asignar }) => ({ id, nombre, curso, administracion, minimo, maximo, pago: pago || 'manual', disponible: disponible_para_asignar }));
      return json({ fondos: abiertos, pendientes, auto: auto || null });
    }
    const d = await request.json().catch(() => null), importe = d?.importe;
    if (d?.accion === 'asignar') {
      if (!UUID.test(d.matricula)) return json({ error: 'peticion_no_valida' }, 400);
      return await asigna(env, fetchImpl, d.matricula, { reserva: () => rpc(env, 'postbeca_assign', { hash, eid: d.matricula }, fetchImpl),
        marca: (m) => rpc(env, 'postbeca_assigned_result', { hash, ...m }, fetchImpl) });
    }
    if (d?.accion === 'auto') {
      if (typeof d.activo !== 'boolean') return json({ error: 'peticion_no_valida' }, 400);
      await rpc(env, 'postbeca_auto_set', { hash, activo: d.activo }, fetchImpl);
      return json({ ok: true });
    }
    if (!UUID.test(d?.matricula) || !UUID.test(d?.fondo) || typeof importe !== 'number' || !(importe > 0 && importe < 1e9) || dosDecimales(importe) !== importe) return json({ error: 'peticion_no_valida' }, 400);
    const [p] = (await rpc(env, 'postbeca_claim', { hash, eid: d.matricula, nuevo_fondo: d.fondo, nuevo_importe: importe }, fetchImpl)) || [];
    const marca = (nuevo_estado, beneficiario, texto) => rpc(env, 'postbeca_update', { hash, eid: d.matricula, nuevo_estado, nuevo_objetivo: null, nuevo_beneficiario: beneficiario, texto }, fetchImpl);
    return await conBanco(marca, 'procesando', async () => {
      noEsResponsable(p.dip, env);
      const ben = await buscaBeneficiario(env, fetchImpl, d.fondo, p.dip);
      if (ben?.estado !== 'inscrito' || !UUID.test(ben.id)) throw new Rechazo('La persona no está inscrita en el fondo: asígnala antes');
      await banco(env, fetchImpl, `/${d.fondo}/beneficiarios/${ben.id}/emitir`, { method: 'POST', headers: { 'Idempotency-Key': `pedu-${d.matricula}-${p.intento}` }, body: { importe, dip_actor: responsable(env) } });
      await marca('emitida', ben.id, null);
    });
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
