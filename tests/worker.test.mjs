import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { ejecuta, config } from '../api/_lib/email/procesa.mjs';
import { handle as cron } from '../api/cron/email.mjs';
import { handle as baja } from '../api/email/baja.mjs';
import { firma } from '../api/_lib/email/tokens.mjs';

const UID = '123e4567-e89b-12d3-a456-426614174000', GID = '223e4567-e89b-12d3-a456-426614174000';
const ENV = { GMAIL_CLIENT_ID: 'i', GMAIL_CLIENT_SECRET: 's', GMAIL_REFRESH_TOKEN: 'r', GMAIL_SENDER: 'PlacetaEDU <edu@example.org>', PUBLIC_SUPABASE_URL: 'https://abc.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'srv', PUBLIC_SITE_URL: 'https://edu.example.org', EMAIL_LINK_SECRET: 'enlace', CRON_SECRET: 'cron-secreto', EMAIL_PAUSE_MS: '0' };
const fila = (id, template, payload, extra = {}) => ({ id, template, priority: 1, user_id: UID, to_email: 'marta@example.org', display_name: 'Marta Puig Serra', payload, attempts: 1, ...extra });
const FILAS = () => [
  fila('e1', 'certificado', { nombre_certificado: 'Marta Puig Serra', curso: 'Competencia digital para el empleo', horas: 20, fecha: '2026-11-20', codigo: 'PEDU-2026-AAAAAA', nota: 79, minimo: 50, modalidad: 'Curso por convenio', cisco: false, entidad: 'Escola Nova', logo_path: `groups/${GID}/logo.png` }),
  fila('e2', 'cisco_alta', { curso: 'Fundamentos de redes', usuario: 'marta@example.org', clase: 'Redes', fecha: '2026-11-18' }),
  fila('e3', 'recordatorio', { curso: 'Fundamentos de redes', slug: 'fundamentos-de-redes', dias: 10, hechas: 2, total: 10 }, { priority: 3 })
];
function entorno({ filas = FILAS(), gmail = () => new Response(JSON.stringify({ id: 'g' }), { status: 200 }) } = {}) {
  const llamadas = { rpc: [], envios: [], storage: [] };
  const fetchImpl = async (u, i = {}) => {
    u = String(u);
    if (u.includes('oauth2.googleapis.com')) return new Response(JSON.stringify({ access_token: 'AT', expires_in: 3600 }), { status: 200 });
    if (u.includes('gmail.googleapis.com')) { llamadas.envios.push(JSON.parse(i.body).raw); return gmail(llamadas.envios.length); }
    if (u.includes('/storage/v1/object/center-logos/')) { llamadas.storage.push(u); return new Response(readFileSync(new URL('./fixtures/logo-ok.png', import.meta.url)), { status: 200 }); }
    const m = /\/rest\/v1\/rpc\/(\w+)/.exec(u); const args = JSON.parse(i.body || '{}'); llamadas.rpc.push([m[1], args]);
    const salida = { claim_email_batch: filas, enqueue_inactivity_reminders: 5, email_requeue_stuck: 0 }[m[1]] ?? null;
    return new Response(JSON.stringify(salida), { status: 200 });
  };
  return { fetchImpl, llamadas, sleep: async () => {} };
}
const mime = (raw) => Buffer.from(raw.replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8');

test('configuracion: el tope de Gmail (2000) nunca se supera y la reserva es menor que el limite', () => {
  assert.equal(config({ EMAIL_DAILY_LIMIT: '5000' }).limite, 2000);
  assert.equal(config({}).limite, 2000); assert.equal(config({}).reserva, 400); assert.equal(config({}).dias, 10); assert.equal(config({}).maximo, 3);
  const c = config({ EMAIL_DAILY_LIMIT: '100', EMAIL_RESERVE_URGENT: '500' }); assert.ok(c.reserva < c.limite);
  assert.equal(config({ EMAIL_DAILY_LIMIT: 'abc' }).limite, 2000); assert.equal(config({ EMAIL_DAILY_LIMIT: '0' }).limite, 1);
});
test('ejecuta: genera recordatorios, reclama con los topes y envia todo, marcando cada correo', async () => {
  const { fetchImpl, llamadas, sleep } = entorno();
  const r = await ejecuta({ env: { ...ENV, EMAIL_DAILY_LIMIT: '1500', EMAIL_RESERVE_URGENT: '300', EMAIL_BATCH: '25', REMINDER_DAYS: '10', REMINDER_MAX: '3' }, fetchImpl, sleep });
  assert.deepEqual([r.reclamados, r.enviados, r.fallidos, r.aplazados, r.recordatoriosNuevos], [3, 3, 0, 0, 5]);
  const claim = llamadas.rpc.find(([n]) => n === 'claim_email_batch')[1]; assert.deepEqual(claim, { max_n: 25, daily_limit: 1500, reserve: 300 });
  assert.deepEqual(llamadas.rpc.find(([n]) => n === 'enqueue_inactivity_reminders')[1], { dias: 10, maximo: 3 });
  assert.deepEqual(llamadas.rpc.filter(([n]) => n === 'email_mark').map(([, a]) => [a.eid, a.st]), [['e1', 'sent'], ['e2', 'sent'], ['e3', 'sent']]);
});
test('el certificado sale con PDF adjunto (firma, entidad y logo del centro); los demas correos, sin adjuntos', async () => {
  const { fetchImpl, llamadas, sleep } = entorno();
  await ejecuta({ env: ENV, fetchImpl, sleep });
  const [cert, cisco, rec] = llamadas.envios.map(mime);
  assert.match(cert, /^From: "PlacetaEDU" <edu@example\.org>/m); assert.match(cert, /Content-Type: multipart\/mixed/); assert.match(cert, /filename="certificado-PEDU-2026-AAAAAA\.pdf"/);
  const pdf = Buffer.from(/Content-Transfer-Encoding: base64\r\n\r\n(JVBER[\s\S]*?)\r\n--mix_/.exec(cert)[1].replace(/\r\n/g, ''), 'base64');
  assert.equal(pdf.subarray(0, 5).toString(), '%PDF-'); assert.ok(pdf.toString('latin1').includes('/Subtype /Image')); assert.ok(!pdf.toString('latin1').includes('MUESTRA'));
  assert.equal(llamadas.storage.length, 1); assert.ok(llamadas.storage[0].endsWith(`center-logos/groups/${GID}/logo.png`));
  assert.ok(!/multipart\/mixed|application\/pdf/.test(cisco)); assert.ok(!/multipart\/mixed|application\/pdf/.test(rec));
  assert.match(rec, /List-Unsubscribe-Post: List-Unsubscribe=One-Click/); assert.ok(rec.includes(`List-Unsubscribe: <https://edu.example.org/api/email/baja?u=${UID}&t=${firma(UID, 'enlace')}>`));
});
test('si Gmail agota el cupo, lo pendiente se libera para otro dia y se detiene el envio', async () => {
  const { fetchImpl, llamadas, sleep } = entorno({ gmail: (n) => (n === 1 ? new Response(JSON.stringify({ id: 'ok' }), { status: 200 }) : new Response(JSON.stringify({ error: { message: 'x', errors: [{ reason: 'dailyLimitExceeded' }] } }), { status: 403 })) });
  const r = await ejecuta({ env: ENV, fetchImpl, sleep, ahora: () => new Date('2026-11-24T10:00:00Z') });
  assert.deepEqual([r.enviados, r.aplazados], [1, 2]); assert.match(r.motivo, /Limite de Gmail/); assert.equal(llamadas.envios.length, 2);
  const lib = llamadas.rpc.filter(([n]) => n === 'email_release'); assert.deepEqual(lib.map(([, a]) => a.eid), ['e2', 'e3']); assert.equal(lib[0][1].hasta, '2026-11-24T16:00:00.000Z');
});
test('un error definitivo marca el correo como fallido y sigue con los demas; uno transitorio se reintenta', async () => {
  const { fetchImpl, llamadas, sleep } = entorno({ gmail: (n) => (n === 1 ? new Response(JSON.stringify({ error: { message: 'Invalid To header' } }), { status: 400 }) : new Response(JSON.stringify({ id: 'ok' }), { status: 200 })) });
  const r = await ejecuta({ env: ENV, fetchImpl, sleep });
  assert.deepEqual([r.enviados, r.fallidos], [2, 1]);
  assert.deepEqual(llamadas.rpc.filter(([n]) => n === 'email_mark').map(([, a]) => [a.eid, a.st]), [['e1', 'failed'], ['e2', 'sent'], ['e3', 'sent']]);
  const t = entorno({ gmail: () => new Response(JSON.stringify({ error: { message: 'caido' } }), { status: 503 }) });
  const r2 = await ejecuta({ env: ENV, fetchImpl: t.fetchImpl, sleep: t.sleep });
  assert.equal(r2.fallidos, 3); assert.ok(t.llamadas.rpc.filter(([n]) => n === 'email_mark').every(([, a]) => a.st === 'retry'));
});
test('plantilla o direccion invalida: fallido sin tocar Gmail', async () => {
  const { fetchImpl, llamadas, sleep } = entorno({ filas: [fila('x1', 'inexistente', {}), fila('x2', 'cisco_alta', { curso: 'c', usuario: 'u', clase: 'k', fecha: '2026-11-18' }, { to_email: 'no-es-correo' })] });
  const r = await ejecuta({ env: ENV, fetchImpl, sleep });
  assert.deepEqual([r.enviados, r.fallidos], [0, 2]); assert.equal(llamadas.envios.length, 0);
});
test('sin credenciales de Gmail o de Supabase no se envia nada', async () => {
  await assert.rejects(ejecuta({ env: { ...ENV, GMAIL_REFRESH_TOKEN: '' }, ...entorno() }), { name: 'AuthError' });
  await assert.rejects(ejecuta({ env: { ...ENV, SUPABASE_SERVICE_ROLE_KEY: '' }, ...entorno() }), { name: 'AuthError' });
});

/* ---------- Endpoint cron ---------- */
const req = (m = 'GET', h = {}) => new Request('https://edu.example.org/api/cron/email', { method: m, headers: h });
test('cron: exige el secreto, rechaza metodos y no filtra detalles internos', async () => {
  assert.equal((await cron(req('GET'), ENV)).status, 401); assert.equal((await cron(req('GET', { authorization: 'Bearer otro' }), ENV)).status, 401);
  assert.equal((await cron(req('GET'), { ...ENV, CRON_SECRET: '' })).status, 500); assert.equal((await cron(req('PUT', { authorization: 'Bearer cron-secreto' }), ENV)).status, 405);
  const { fetchImpl, sleep } = entorno({ filas: [] });
  const ok = await cron(req('POST', { authorization: 'Bearer cron-secreto' }), ENV, { fetchImpl, sleep }); const j = await ok.json();
  assert.equal(ok.status, 200); assert.equal(j.ok, true); assert.equal(j.enviados, 0); assert.equal(ok.headers.get('cache-control'), 'no-store');
  const mal = await cron(req('GET', { authorization: 'Bearer cron-secreto' }), { ...ENV, GMAIL_REFRESH_TOKEN: '' }); assert.equal(mal.status, 500);
});

test('envio desde el campus: exige sesion y origen propio; solo administracion ve el resultado', async () => {
  const sesion = `__Host-pe_sesion=${'s'.repeat(43)}`, env = { ...ENV, PUBLIC_SITE_URL: 'https://edu.example.org' };
  const pide = (h) => new Request('https://edu.example.org/api/cron/email', { method: 'POST', headers: h });
  assert.equal((await cron(pide({ origin: 'https://mal.example', cookie: sesion }), env)).status, 401);
  assert.equal((await cron(pide({ origin: 'https://edu.example.org' }), env)).status, 401);
  for (const [admin, claves] of [[false, ['ok']], [true, null]]) {
    const base = entorno({ filas: [] });
    const fetchImpl = async (u, i) => {
      if (String(u).endsWith('/rpc/auth_session')) return new Response(JSON.stringify([{ user_id: UID }]));
      if (String(u).endsWith('/rpc/postbeca_admin')) return new Response(admin ? '[]' : '{"code":"42501"}', { status: admin ? 200 : 403 });
      return base.fetchImpl(u, i);
    };
    const j = await (await cron(pide({ origin: 'https://edu.example.org', cookie: sesion }), env, { fetchImpl, sleep: base.sleep })).json();
    if (claves) assert.deepEqual(Object.keys(j), claves); else assert.equal(j.enviados, 0);
  }
});

/* ---------- Baja de recordatorios ---------- */
test('baja: GET solo confirma (los escaneres no dan de baja), POST aplica, enlaces falsos se rechazan', async () => {
  const t = firma(UID, 'enlace'), url = `https://edu.example.org/api/email/baja?u=${UID}&t=${t}`; let rpc = [];
  const f = async (u, i) => { rpc.push([u, JSON.parse(i.body)]); return new Response('null', { status: 200 }); };
  const g = await baja(new Request(url), ENV, f); assert.equal(g.status, 200); assert.match(await g.text(), /<form method="post"/); assert.equal(rpc.length, 0);
  const p = await baja(new Request(url, { method: 'POST', body: 'List-Unsubscribe=One-Click', headers: { 'content-type': 'application/x-www-form-urlencoded' } }), ENV, f);
  assert.equal(p.status, 200); assert.deepEqual(rpc, [['https://abc.supabase.co/rest/v1/rpc/email_set_reminders', { uid: UID, activo: false }]]);
  assert.match(p.headers.get('content-security-policy'), /default-src 'none'/);
  assert.equal((await baja(new Request(url.replace(/.$/, 'f').replace(t.slice(0, 5), '00000')), ENV, f)).status, 400);
  assert.equal((await baja(new Request(`https://edu.example.org/api/email/baja?u=${UID}`), ENV, f)).status, 400);
  assert.equal((await baja(new Request(url, { method: 'POST' }), { ...ENV, SUPABASE_SERVICE_ROLE_KEY: '' }, f)).status, 503);
});

test('baja de novedades: su firma no vale para recordatorios y llama a su funcion', async () => {
  const { handle: baja } = await import('../api/email/baja.mjs'), { urlBaja } = await import('../api/_lib/email/tokens.mjs');
  const env = { ...ENV, EMAIL_LINK_SECRET: 'k'.repeat(32) }, url = urlBaja('https://edu.example.org', UID, env.EMAIL_LINK_SECRET, 'news'), llamadas = [];
  const f = async (u) => { llamadas.push(String(u)); return new Response('{}'); };
  assert.equal((await baja(new Request(url, { method: 'POST' }), env, f)).status, 200);
  assert.match(llamadas[0], /rpc\/email_set_news$/);
  assert.equal((await baja(new Request(url.replace('&tipo=news', ''), { method: 'POST' }), env, f)).status, 400);
});
