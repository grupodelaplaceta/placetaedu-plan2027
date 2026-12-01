// PostBecas. Los pagos son automaticos (los activa administracion); las reglas de dinero las aplica Placeta One.
//   GET  /api/postbecas  administracion con segundo factor: fondos, matriculas y estado
//   POST { accion: 'auto', activo }                administracion activa o detiene los pagos
//   POST { accion: 'sincronizar' }                 la persona pone al dia sus matriculas (no elige importes)
//   POST { accion: 'sincronizar', matricula }      administracion repite una matricula
// Al empezar se inscribe con el maximo; lo aprobado se programa para el viernes siguiente; al acabar se paga el resto.
// Ante el banco firma siempre RESPONSABLE_DIP.
import { configurado, json, rpc, sitio } from './_lib/auth/comun.mjs';
import { mfaConfigurado } from './_lib/auth/totp.mjs';
import { UUID, abre, clavePostbecas, llama, responsable, sesionDe, urlOne } from './_lib/placeta/comun.mjs';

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

function noEsResponsable(dip, env) {
  if (dip === responsable(env)) throw new Rechazo('La persona responsable no puede cobrar una PostBeca');
}
export const fondos = async (env, fetchImpl) => (await banco(env, fetchImpl, '')).fondos || [];
const centimos = (n) => Math.round(Number(n || 0) * 100);
const sinEspacios = (v) => String(v || '').replace(/\s/g, '').toUpperCase();
const hoyMadrid = (ms) => new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Madrid' }).format(ms);
// El viernes siguiente (nunca hoy: el banco solo programa fechas posteriores).
export function viernesSiguiente(ms) {
  const d = new Date(`${hoyMadrid(ms)}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + (((5 - d.getUTCDay() + 7) % 7) || 7));
  return d.toISOString().slice(0, 10);
}

// Deja el banco como corresponde a una matricula. Lo pagado y lo programado se leen siempre del banco,
// y cada emision lleva una clave que depende de ese estado: repetir no paga dos veces.
async function matricula(env, fetchImpl, t, lista, ahora, visto) {
  if (t.compartido) throw new Rechazo('El fondo está en más de un curso: cada curso necesita el suyo');
  const dip_actor = responsable(env);
  let ben = await buscaBeneficiario(env, fetchImpl, t.fondo, t.dip);
  if (t.abandono) {
    if (ben?.estado === 'inscrito') await banco(env, fetchImpl, `/${t.fondo}/beneficiarios/${ben.id}`, { method: 'DELETE', body: { dip_actor } });
    return { estado: 'baja', pagado: Number(ben?.emitido || 0), programado: 0, fecha: null };
  }
  noEsResponsable(t.dip, env);
  const fondo = lista.find((f) => f.id === t.fondo);
  if (!fondo || fondo.estado !== 'abierto' || fondo.caducado) throw new Rechazo('El fondo no está abierto en Placeta One');
  if ((fondo.pago || 'manual') !== 'manual') throw new Rechazo('El fondo debe ser de pago manual: los pagos los ordena PlacetaEDU');
  if (!fondo.caduca) throw new Rechazo('El fondo necesita fecha de caducidad para programar los pagos');
  const maximo = Number(t.maximo), iban = abre(t.iban_enc, t.user_id, 'iban', env);
  // Inscrita con otra cuenta y con dinero por cobrar: baja y alta en la que corresponde (lo ya pagado se conserva).
  if (ben?.estado === 'inscrito' && ben.iban && sinEspacios(ben.iban) !== sinEspacios(iban) && centimos(ben.emitido) < centimos(maximo)) {
    await banco(env, fetchImpl, `/${t.fondo}/beneficiarios/${ben.id}`, { method: 'DELETE', body: { dip_actor } });
    ben = null;
  }
  if (ben?.estado !== 'inscrito') {
    ben = (await banco(env, fetchImpl, `/${t.fondo}/beneficiarios`, { method: 'POST', body: { dip: t.dip, iban, importe: maximo, referencia: 'PlacetaEDU', dip_actor } })).beneficiario;
  } else if (centimos(ben.asignado) < centimos(maximo)) {
    await banco(env, fetchImpl, `/${t.fondo}/beneficiarios/${ben.id}`, { method: 'PATCH', body: { importe: maximo, motivo: 'Curso en PlacetaEDU', dip_actor } });
  }
  if (!UUID.test(ben?.id)) throw new Error('Respuesta sin beneficiario');
  visto.fondo = t.fondo;
  const base = `/${t.fondo}/beneficiarios/${ben.id}`, ficha = (await banco(env, fetchImpl, base)).beneficiario;
  if (!ficha || !Array.isArray(ficha.programadas)) throw new Error('Respuesta sin datos del beneficiario');
  let pendientes = ficha.programadas.filter((x) => x.estado === 'pendiente');
  let pagado = centimos(ficha.emitido), programado = pendientes.reduce((n, x) => n + centimos(x.importe), 0);
  const ganado = centimos(t.ganado);
  // Curso acabado (todo se paga ya) o aprobado menor que lo preparado (examen anulado): se cancela lo programado.
  if (pendientes.length && (t.completo || ganado < pagado + programado)) {
    for (const x of pendientes) await banco(env, fetchImpl, `${base}/programadas/${x.id}`, { method: 'DELETE', body: { dip_actor } });
    pendientes = []; programado = 0;
  }
  const resto = ganado - pagado - programado;
  let fecha = pendientes.map((x) => String(x.fecha)).sort()[0] || null;
  if (resto > 0) {
    const cuando = t.completo ? null : viernesSiguiente(ahora());
    if (cuando && cuando > String(fondo.caduca)) throw new Rechazo('El fondo caduca antes del próximo viernes');
    const clave = `pedu-${t.enrollment_id}-${cuando ? `p${ficha.programadas.length}-${pagado}-${programado}-${resto}-${cuando.replaceAll('-', '')}` : `t${pagado}-${resto}`}`;
    await banco(env, fetchImpl, `${base}/emitir`, { method: 'POST', headers: { 'Idempotency-Key': clave }, body: { importe: resto / 100, ...(cuando ? { fecha: cuando } : {}), dip_actor } });
    if (cuando) { programado += resto; fecha = fecha || cuando; } else pagado += resto;
  }
  return { estado: 'ok', pagado: pagado / 100, programado: programado / 100, fecha: programado ? fecha : null };
}

// Procesa de una en una. Rechazo seguro del banco: «rechazada»; respuesta dudosa: «pendiente» y se repite.
export async function sincroniza(env, fetchImpl, trabajos, ahora = Date.now) {
  const cuenta = { hechas: 0, rechazadas: 0, pendientes: 0, aplazadas: 0 }, detalles = [], inicio = ahora();
  if (!trabajos.length) return { cuenta, detalles };
  const lista = await fondos(env, fetchImpl);
  for (const t of trabajos) {
    if (ahora() - inicio > 45000) { cuenta.aplazadas += 1; continue; }
    const visto = {};
    let r;
    try { r = await matricula(env, fetchImpl, t, lista, ahora, visto); cuenta.hechas += 1; } catch (e) {
      const seguro = e instanceof Rechazo, texto = String(e.message).slice(0, 200);
      r = { estado: seguro ? 'rechazada' : 'pendiente', pagado: null, programado: null, fecha: null, texto };
      cuenta[seguro ? 'rechazadas' : 'pendientes'] += 1; detalles.push(texto);
      console.error(`postbecas: ${texto}`);
    }
    await rpc(env, 'postbeca_sync_result', { eid: t.enrollment_id, nuevo_estado: r.estado, nuevo_fondo: r.estado === 'baja' ? t.fondo : visto.fondo || null, nuevo_maximo: Number(t.maximo), nuevo_ganado: Number(t.ganado),
      nuevo_pagado: r.pagado, nuevo_programado: r.programado, nueva_fecha: r.fecha, acabado: Boolean(t.completo), texto: r.texto || null }, fetchImpl);
  }
  return { cuenta, detalles };
}

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch) {
  if (!['GET', 'POST'].includes(request.method)) return json({ error: 'method_not_allowed' }, 405);
  if (!configurado(env) || !mfaConfigurado(env) || !clavePostbecas(env) || !urlOne(env) || !responsable(env)) return json({ error: 'not_configured' }, 503);
  const hash = sesionDe(request, env);
  if (!hash) return json({ error: 'sin_sesion' }, 401);
  if (request.method === 'POST' && request.headers.get('origin') !== sitio(env)) return json({ error: 'forbidden' }, 403);
  try {
    if (request.method === 'GET') {
      const matriculas = await rpc(env, 'postbeca_panel', { hash }, fetchImpl);   // exige administracion antes de consultar el banco
      const [auto] = (await rpc(env, 'postbeca_auto_state', { hash }, fetchImpl)) || [];
      const abiertos = (await fondos(env, fetchImpl)).filter((f) => f.estado === 'abierto')
        .map(({ id, nombre, curso, administracion, minimo, maximo, pago, caduca, disponible_para_asignar }) => ({ id, nombre, curso, administracion, minimo, maximo, pago: pago || 'manual', caduca: caduca || null, disponible: disponible_para_asignar }));
      return json({ fondos: abiertos, matriculas, auto: auto || null });
    }
    const d = await request.json().catch(() => null);
    if (d?.accion === 'auto') {
      if (typeof d.activo !== 'boolean') return json({ error: 'peticion_no_valida' }, 400);
      await rpc(env, 'postbeca_auto_set', { hash, activo: d.activo }, fetchImpl);
      return json({ ok: true });
    }
    if (d?.accion !== 'sincronizar' || (d.matricula !== undefined && !UUID.test(d.matricula))) return json({ error: 'peticion_no_valida' }, 400);
    // Sin matricula: la propia persona (al avanzar en un curso). Con matricula: administracion. Los importes salen de la base.
    const propia = d.matricula === undefined;
    const trabajos = (await rpc(env, propia ? 'postbeca_sync_own' : 'postbeca_sync_admin', propia ? { hash } : { hash, eid: d.matricula }, fetchImpl)) || [];
    const { cuenta, detalles } = await sincroniza(env, fetchImpl, trabajos);
    if (propia) return json({ ok: true });
    if (!trabajos.length) return json({ error: 'rechazada', detalle: 'No hay nada que hacer: revisa que los pagos estén activados y que la persona tenga PlacetaID, cuenta y fondo.' }, 422);
    if (cuenta.rechazadas) return json({ error: 'rechazada', detalle: detalles[0] }, 422);
    if (cuenta.pendientes) return json({ error: 'sin_confirmar' }, 502);
    return json({ ok: true });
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
