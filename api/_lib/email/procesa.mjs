// Proceso de envio de la cola de correos. Prioridad 1 y 2 primero; los recordatorios (prioridad 3, aplazables) solo usan lo que sobra
// del tope diario menos una reserva para urgentes. Lo que no cabe se queda en cola para otro dia.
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
  return { limite, reserva: entero(env.EMAIL_RESERVE_URGENT, Math.min(400, limite - 1), 0, limite - 1), lote: entero(env.EMAIL_BATCH, 40, 1, 200), pausa: entero(env.EMAIL_PAUSE_MS, 600, 0, 5000), dias: entero(env.REMINDER_DAYS, 10, 1, 90), maximo: entero(env.REMINDER_MAX, 3, 1, 20) };
}
function supabase(env, fetchImpl) {
  const base = String(env.PUBLIC_SUPABASE_URL || '').replace(/\/$/, ''), key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!/^https:\/\//.test(base) || !key) throw new AuthError('Falta la configuracion de Supabase en el entorno');
  const h = { apikey: key, Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' };
  return {
    async rpc(nombre, args = {}) { const r = await fetchImpl(`${base}/rest/v1/rpc/${nombre}`, { method: 'POST', headers: h, body: JSON.stringify(args) }); const t = await r.text(); if (!r.ok) throw new Error(`RPC ${nombre}: ${r.status}`); return t ? JSON.parse(t) : null; },
    async logo(path) { if (!LOGO.test(path || '')) return null; const r = await fetchImpl(`${base}/storage/v1/object/center-logos/${path}`, { headers: { apikey: key, Authorization: `Bearer ${key}` } }); return r.ok ? Buffer.from(await r.arrayBuffer()) : null; }
  };
}

export async function construye(fila, env, db) {
  const site = String(env.PUBLIC_SITE_URL || '').replace(/\/$/, ''), d = { ...fila.payload, nombre: fila.display_name, site };
  if (fila.template === 'recordatorio' && env.EMAIL_LINK_SECRET) d.urlBaja = urlBaja(site, fila.user_id, env.EMAIL_LINK_SECRET);
  if (fila.template === 'recordatorio' && d.slug) d.urlCurso = `${site}/acceder.html?curso=${encodeURIComponent(d.slug)}`;
  const r = render(fila.template, d), adjuntos = [];
  if (fila.template === 'certificado') {
    const logo = d.logo_path ? await db.logo(d.logo_path) : null;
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
  const filas = (await db.rpc('claim_email_batch', { max_n: cfg.lote, daily_limit: cfg.limite, reserve: cfg.reserva })) || [];
  res.reclamados = filas.length;
  for (let i = 0; i < filas.length; i++) {
    const f = filas[i];
    try {
      const m = await construye(f, env, db);
      await gmail.send(rawGmail(buildMime({ from: env.GMAIL_SENDER, to: `${f.display_name ? `"${String(f.display_name).replace(/["\\\r\n]/g, ' ')}" ` : ''}<${f.to_email}>`, subject: m.subject, text: m.text, html: m.html, attachments: m.adjuntos, headers: m.headers || {} })));
      await db.rpc('email_mark', { eid: f.id, st: 'sent', err: null }); res.enviados++;
    } catch (e) {
      if (e instanceof QuotaError || e instanceof AuthError) {   // se para: lo pendiente vuelve a la cola para mas tarde
        const hasta = new Date(ahora().getTime() + (e instanceof QuotaError ? 6 : 1) * 3600e3).toISOString();
        for (const r of filas.slice(i)) { await db.rpc('email_release', { eid: r.id, hasta }); res.aplazados++; }
        res.motivo = e.message; return res;
      }
      const reintentable = e instanceof SendError ? e.retry : false;
      await db.rpc('email_mark', { eid: f.id, st: reintentable && f.attempts < 5 ? 'retry' : 'failed', err: String(e.message).slice(0, 300) }); res.fallidos++;
    }
    if (cfg.pausa && i < filas.length - 1) await sleep(cfg.pausa);   // la API de Gmail limita el ritmo por usuario
  }
  return res;
}
