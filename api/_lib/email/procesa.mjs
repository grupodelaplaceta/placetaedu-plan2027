// Proceso de envio de la cola de correos. Prioridad 1 y 2 primero; los recordatorios (prioridad 3, aplazables) solo usan lo que sobra
// del tope diario menos una reserva para urgentes. Lo que no cabe se queda en cola para otro dia.
import { cabecerasServidor, servidorConfigurado } from '../supabase.mjs';
import { buildMime, rawGmail } from './mime.mjs';
import { createGmail, QuotaError, AuthError, SendError } from './gmail.mjs';
import { render } from './templates.mjs';
import { urlBaja } from './tokens.mjs';
import { certificadoPdf } from '../../../scripts/pdf.mjs';

export const TOPE_GMAIL = 2000;
const LOGO = /^groups\/[0-9a-f-]{36}\/[A-Za-z0-9._-]{1,80}$/;
const entero = (v, def, min, max) => { const n = Number(v); return Number.isFinite(n) && v !== '' && v != null ? Math.min(max, Math.max(min, Math.trunc(n))) : def; };
export function config(env) {
  const limite = entero(env.EMAIL_DAILY_LIMIT, TOPE_GMAIL, 1, TOPE_GMAIL);
  return { limite, reserva: entero(env.EMAIL_RESERVE_URGENT, Math.min(400, limite - 1), 0, limite - 1), lote: entero(env.EMAIL_BATCH, 40, 1, 200), pausa: entero(env.EMAIL_PAUSE_MS, 600, 0, 5000), presupuesto: entero(env.EMAIL_BUDGET_MS, 45000, 1000, 55000), dias: entero(env.REMINDER_DAYS, 10, 1, 90), maximo: entero(env.REMINDER_MAX, 3, 1, 20) };
}
function supabase(env, fetchImpl) {
  const base = String(env.PUBLIC_SUPABASE_URL || '').replace(/\/$/, '');
  if (!servidorConfigurado(env)) throw new AuthError('Falta la configuracion de Supabase en el entorno');
  const h = () => cabecerasServidor(env, { 'Content-Type': 'application/json' });
  return {
    async rpc(nombre, args = {}) { const r = await fetchImpl(`${base}/rest/v1/rpc/${nombre}`, { method: 'POST', headers: h(), body: JSON.stringify(args) }); const t = await r.text(); if (!r.ok) throw new Error(`RPC ${nombre}: ${r.status}`); return t ? JSON.parse(t) : null; },
    async logo(path) { if (!LOGO.test(path || '')) return null; const r = await fetchImpl(`${base}/storage/v1/object/center-logos/${path}`, { headers: cabecerasServidor(env) }); if (r.status >= 500 || r.status === 429) throw new SendError('No se pudo leer el logo del centro', { status: r.status, retry: true }); return r.ok ? Buffer.from(await r.arrayBuffer()) : null; }
  };
}

export async function construye(fila, env, db) {
  const site = String(env.PUBLIC_SITE_URL || '').replace(/\/$/, ''), d = { ...fila.payload, nombre: fila.display_name, site, identidad: env.EMAIL_LEGAL_IDENTITY };
  if (fila.template === 'recordatorio' && env.EMAIL_LINK_SECRET) d.urlBaja = urlBaja(site, fila.user_id, env.EMAIL_LINK_SECRET);
  if (fila.template === 'boletin' || (fila.template === 'mensaje' && d.comercial)) {   // sin baja no sale ninguna promocion
    if (!env.EMAIL_LINK_SECRET || !fila.user_id) throw new SendError('Promocion sin enlace de baja', { retry: false });
    d.urlBaja = urlBaja(site, fila.user_id, env.EMAIL_LINK_SECRET, 'news');
  }
  if (fila.template === 'recordatorio' && d.slug) d.urlCurso = `${site}/acceder.html?curso=${encodeURIComponent(d.slug)}`;
  const r = render(fila.template, d), adjuntos = [];
  if (fila.template === 'certificado') {
    const logo = d.logo_path ? await db.logo(d.logo_path).catch((e) => { throw e instanceof SendError ? e : new SendError('No se pudo leer el logo del centro', { retry: true }); }) : null;
    adjuntos.push({ filename: r.attachmentName, contentType: 'application/pdf', data: certificadoPdf({
      nombre: d.nombre_certificado || d.nombre, curso: d.curso, horas: d.horas, fecha: d.fecha, codigo: d.codigo, nota: d.nota, minimo: d.minimo, modalidad: d.modalidad,
      cisco: d.cisco === true, muestra: false, firma: true, entidad: d.entidad ? { nombre: d.entidad, logo } : null }) });
  }
  return { ...r, adjuntos };
}

export async function ejecuta({ env = process.env, fetchImpl = globalThis.fetch, sleep = (ms) => new Promise((r) => setTimeout(r, ms)), ahora = () => new Date() } = {}) {
  const cfg = config(env), db = supabase(env, fetchImpl), gmail = createGmail(env, { fetchImpl, sleep });
  const res = { reclamados: 0, enviados: 0, fallidos: 0, aplazados: 0, recordatoriosNuevos: 0, motivo: null };
  await db.rpc('email_requeue_stuck');
  res.recordatoriosNuevos = Number(await db.rpc('enqueue_inactivity_reminders', { dias: cfg.dias, maximo: cfg.maximo })) || 0;
  // Boletin mensual: si la base aun no tiene la actualizacion 0025, el resto del envio sigue.
  await db.rpc('enqueue_course_digest', { minimo: 3, dias: 30 }).catch((e) => console.error(`boletin: ${String(e.message).slice(0, 150)}`));
  // Certificados de matriculas superadas que no se emitieron al momento (o anteriores a 0030).
  res.certificados = Number(await db.rpc('certificate_sweep').catch((e) => { if (!/404/.test(e.message)) console.error(`certificados: ${String(e.message).slice(0, 150)}`); return 0; })) || 0;
  // Soporte: avisa a administracion de los mensajes con mas de 24 h sin respuesta (sin 0029, la funcion no existe y se ignora).
  res.soporteAvisado = Number(await db.rpc('support_escalate').catch((e) => { if (!/404/.test(e.message)) console.error(`soporte: ${String(e.message).slice(0, 150)}`); return 0; })) || 0;
  const filas = (await db.rpc('claim_email_batch', { max_n: cfg.lote, daily_limit: cfg.limite, reserve: cfg.reserva })) || [];
  res.reclamados = filas.length;
  const inicio = ahora().getTime();
  const libera = async (pendientes, hasta) => { for (const r of pendientes) { await db.rpc('email_release', { eid: r.id, hasta }); res.aplazados++; } };
  for (let i = 0; i < filas.length; i++) {
    const f = filas[i];
    // La funcion tiene un tiempo maximo: antes de agotarlo, lo que queda vuelve a la cola para la siguiente ejecucion.
    if (ahora().getTime() - inicio >= cfg.presupuesto) { await libera(filas.slice(i), ahora().toISOString()); res.motivo = 'Tiempo de ejecucion agotado'; return res; }
    if (String(f.to_email).endsWith('.invalid')) { await db.rpc('email_mark', { eid: f.id, st: 'failed', err: 'Cuenta de prueba sin correo' }); res.fallidos++; continue; }
    try {
      const m = await construye(f, env, db);
      const nombre = String(f.display_name || '').replace(/["\\<>\r\n\0]/g, ' ').trim();
      await gmail.send(rawGmail(buildMime({ from: env.GMAIL_SENDER, to: nombre ? `"${nombre}" <${f.to_email}>` : f.to_email, subject: m.subject, text: m.text, html: m.html, attachments: m.adjuntos, headers: m.headers || {} })));
    } catch (e) {
      if (e instanceof QuotaError || e instanceof AuthError) {   // se para: lo pendiente vuelve a la cola para mas tarde
        await libera(filas.slice(i), new Date(ahora().getTime() + (e instanceof QuotaError ? 6 : 1) * 3600e3).toISOString());
        res.motivo = e.message; return res;
      }
      const reintentable = e instanceof SendError ? e.retry : false;
      await db.rpc('email_mark', { eid: f.id, st: reintentable && f.attempts < 5 ? 'retry' : 'failed', err: String(e.message).slice(0, 300) }); res.fallidos++;
      continue;
    }
    // El correo ya ha salido: un fallo al anotarlo nunca debe contarlo como fallido.
    res.enviados++;
    if (!(await anota(db, f.id, sleep))) { await libera(filas.slice(i + 1), ahora().toISOString()); res.motivo = `Enviado pero sin anotar: ${f.id}`; return res; }
    if (cfg.pausa && i < filas.length - 1) await sleep(cfg.pausa);   // la API de Gmail limita el ritmo por usuario
  }
  return res;
}
async function anota(db, id, sleep) {
  for (let intento = 0; intento < 3; intento++) {
    try { await db.rpc('email_mark', { eid: id, st: 'sent', err: null }); return true; } catch { await sleep(500 * 2 ** intento); }
  }
  return false;
}
