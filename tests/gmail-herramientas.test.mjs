import { test } from 'node:test';
import assert from 'node:assert/strict';
import { urlAutorizacion, canjea, ponVariables, AMBITO } from '../scripts/gmail-conectar.mjs';
import { prueba } from '../scripts/gmail-probar.mjs';
import { ejecuta } from '../api/_lib/email/procesa.mjs';
import { createGmail, AuthError } from '../api/_lib/email/gmail.mjs';

const ENV = { GMAIL_CLIENT_ID: 'i', GMAIL_CLIENT_SECRET: 's', GMAIL_REFRESH_TOKEN: 'r', GMAIL_SENDER: 'PlacetaEDU <edu@example.org>', PUBLIC_SUPABASE_URL: 'https://abc.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'srv', PUBLIC_SITE_URL: 'https://edu.example.org', EMAIL_PAUSE_MS: '0' };
const json = (b, status = 200) => new Response(JSON.stringify(b), { status });
const sleep = async () => {};
const fila = (id) => ({ id, template: 'cisco_alta', priority: 1, user_id: 'u', to_email: 'a@example.org', display_name: 'Ana <x>', payload: { curso: 'C', usuario: 'u', clase: 'c', fecha: '2026-11-20' }, attempts: 1 });
function red({ gmail = () => json({ id: 'g' }), mark = () => json(null) } = {}) {
  const rpc = []; let envios = 0;
  return { rpc, get envios() { return envios; }, fetchImpl: async (u, i = {}) => {
    if (String(u).includes('oauth2')) return json({ access_token: 'AT' });
    if (String(u).includes('gmail.googleapis')) { envios++; return gmail(); }
    const n = String(u).split('/rpc/')[1]; rpc.push([n, JSON.parse(i.body)]);
    if (n === 'email_mark') return mark();
    return json(n === 'claim_email_batch' ? [fila('e1'), fila('e2')] : 0);
  } };
}

test('conectar: pide solo enviar correo, con estado y PKCE', () => {
  const u = new URL(urlAutorizacion({ clientId: 'i', redirect: 'http://127.0.0.1:1', estado: 'e', verificador: 'v' }));
  assert.equal(u.searchParams.get('scope'), AMBITO); assert.equal(u.searchParams.get('state'), 'e'); assert.equal(u.searchParams.get('code_challenge_method'), 'S256'); assert.equal(u.searchParams.get('access_type'), 'offline');
});
test('conectar: rechaza respuestas sin permiso o sin token', async () => {
  const d = { clientId: 'i', clientSecret: 's', code: 'c', redirect: 'r', verificador: 'v' };
  assert.equal(await canjea(d, async () => json({ scope: AMBITO, refresh_token: 'rt' })), 'rt');
  await assert.rejects(canjea(d, async () => json({ scope: 'email', refresh_token: 'rt' })), /permiso/);
  await assert.rejects(canjea(d, async () => json({ scope: AMBITO })), /refresco/);
  await assert.rejects(canjea(d, async () => json({ error: 'invalid_grant' }, 400)), /invalid_grant/);
});
test('conectar: actualiza el token sin pisar otros valores', () => {
  const s = ponVariables('A=1\nGMAIL_REFRESH_TOKEN=viejo\nCRON_SECRET=mio\nEMAIL_LINK_SECRET=\n', { GMAIL_REFRESH_TOKEN: 'nuevo' }, { CRON_SECRET: 'x', EMAIL_LINK_SECRET: 'y' });
  assert.equal(s, 'A=1\nGMAIL_REFRESH_TOKEN=nuevo\nCRON_SECRET=mio\nEMAIL_LINK_SECRET=y\n');
});
test('probar: sin direccion no envia; con direccion envia los cuatro; argumentos erroneos no envian', async () => {
  const n = red(), log = () => {};
  assert.equal(await prueba([], ENV, { fetchImpl: n.fetchImpl, log }), 0); assert.equal(n.envios, 0);
  await assert.rejects(prueba(['--a'], ENV, { fetchImpl: n.fetchImpl, log }), /Falta/);
  await assert.rejects(prueba(['--enviar', 'x'], ENV, { fetchImpl: n.fetchImpl, log }), /Uso/);
  await assert.rejects(prueba([], {}, { fetchImpl: n.fetchImpl, log }), /GMAIL_REFRESH_TOKEN/);
  assert.equal(n.envios, 0);
  assert.equal(await prueba(['--a', 'a@example.org'], ENV, { fetchImpl: n.fetchImpl, log }), 4); assert.equal(n.envios, 4);
});
test('un 403 de permisos para el envio y devuelve la cola, sin descartar correos', async () => {
  const gmail = () => json({ error: { message: 'x', errors: [{ reason: 'insufficientPermissions' }] } }, 403);
  const n = red({ gmail });
  await assert.rejects(createGmail(ENV, { fetchImpl: n.fetchImpl, sleep }).send('x'), AuthError);
  const r = await ejecuta({ env: ENV, fetchImpl: n.fetchImpl, sleep });
  assert.deepEqual([r.fallidos, r.aplazados], [0, 2]);
});
test('un correo enviado nunca se marca como fallido aunque falle la anotacion', async () => {
  const n = red({ mark: () => json({}, 500) });
  const r = await ejecuta({ env: ENV, fetchImpl: n.fetchImpl, sleep });
  assert.deepEqual([r.enviados, r.fallidos, r.aplazados], [1, 0, 1]); assert.equal(n.envios, 1);
  assert.ok(n.rpc.filter(([x]) => x === 'email_mark').every(([, a]) => a.st === 'sent'));
});
test('al agotar el tiempo, lo pendiente vuelve a la cola', async () => {
  const n = red(); let t = 0;
  const r = await ejecuta({ env: { ...ENV, EMAIL_BUDGET_MS: '1000' }, fetchImpl: n.fetchImpl, sleep, ahora: () => new Date(t++ * 700) });
  assert.deepEqual([r.enviados, r.aplazados], [1, 1]);
});
