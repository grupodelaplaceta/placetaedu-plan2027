import { test } from 'node:test';
import assert from 'node:assert/strict';
import { handle as inicio } from '../api/auth/placetaid.mjs';
import { handle as vuelta } from '../api/auth/placetaid/callback.mjs';
import { handle as cuenta } from '../api/cuenta.mjs';
import { handle as postbecas } from '../api/postbecas.mjs';
import { handle as viernes } from '../api/cron/postbecas.mjs';
import { abre, guarda } from '../api/_lib/placeta/comun.mjs';

const SITE = 'https://edu.example.org', UID = '123e4567-e89b-12d3-a456-426614174000', DIP = '00000000T';
const M = '20000000-0000-0000-0000-000000000001', F = '30000000-0000-0000-0000-000000000001', B = '40000000-0000-0000-0000-000000000001';
const ENV = { RESPONSABLE_DIP: '33333333P', PUBLIC_SITE_URL: SITE, GOOGLE_CLIENT_ID: 'cid', GOOGLE_CLIENT_SECRET: 'sec', PUBLIC_SUPABASE_URL: 'https://abc.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'srv', SUPABASE_JWT_SECRET: 'x'.repeat(40),
  MFA_SECRET_KEY: 'm'.repeat(40), PLACETAID_CLIENT_ID: 'app', PLACETAONE_API_KEY: 'clave-selector', POSTBECAS_API_KEY: 'clave-becas' };
const SES = `__Host-pe_sesion=${'s'.repeat(43)}`, TOKEN = `a.${Buffer.from('{"exp":4000000000}').toString('base64url')}.c`;
const pet = (ruta, { cookie = SES, method = 'GET', origin = SITE, body } = {}) => new Request(SITE + ruta, { method, headers: { cookie, origin }, body: body && JSON.stringify(body) });
// Red simulada: cada regla es [fragmento, metodo, respuesta, estado]. Guarda las llamadas.
function red(...reglas) {
  const llamadas = [];
  return { llamadas, fetchImpl: async (u, i = {}) => {
    const c = { url: String(u), method: i.method || 'GET', headers: i.headers, body: i.body && JSON.parse(i.body) };
    llamadas.push(c);
    const r = reglas.find(([f, m]) => c.url.includes(f) && c.method === m);
    assert.ok(r, `llamada inesperada ${c.method} ${c.url}`);
    return new Response(JSON.stringify(r[2]), { status: r[3] || 200 });
  } };
}
const registro = (mas = {}) => ({ ok: true, registro: { dip: DIP, ...mas } });
async function ida(modo) {
  const r = await inicio(pet(`/api/auth/placetaid${modo ? `?modo=${modo}` : ''}`), ENV), u = new URL(r.headers.get('location'));
  return { u, estado: u.searchParams.get('state'), cookie: `${r.headers.getSetCookie()[0].split(';')[0]}; ${SES}` };
}

test('PlacetaID: envia con retorno fijo y state; sin configurar no sale del sitio', async () => {
  const { u } = await ida('vincular');
  assert.equal(u.origin, 'https://placetaid-web-plan2027.vercel.app'); assert.equal(u.searchParams.get('service'), 'general');
  assert.equal(u.searchParams.get('redirect_uri'), `${SITE}/api/auth/placetaid/callback`);
  const r = await inicio(pet('/api/auth/placetaid'), { ...ENV, PLACETAID_CLIENT_ID: '' });
  assert.equal(r.headers.get('location'), `${SITE}/campus.html?placetaid=no_configurado`);
});
test('PlacetaID: vincula con el DIP que confirma el servidor y guarda el token cifrado', async () => {
  const i = await ida('vincular'), n = red(['/api/auth/session', 'GET', registro()], ['auth_placetaid_link', 'POST', 'ok']);
  const r = await vuelta(pet(`/api/auth/placetaid/callback?state=${i.estado}&token=${TOKEN}&user=%7B%22dip%22%3A%2299999999R%22%7D`, { cookie: i.cookie }), ENV, n.fetchImpl);
  assert.equal(r.headers.get('location'), `${SITE}/campus.html?placetaid=ok#cuenta`);
  assert.equal(n.llamadas[0].headers.Authorization, `Bearer ${TOKEN}`);
  const a = n.llamadas[1].body;
  assert.equal(a.nuevo_dip, DIP); assert.notEqual(a.token, TOKEN); assert.equal(abre(a.token, DIP, 'placetaid', ENV), TOKEN);
});
test('PlacetaID: entra solo si el DIP esta vinculado', async () => {
  for (const [res, destino, sesion] of [[true, 'dentro', true], [false, 'sin_vincular', false]]) {
    const i = await ida(), n = red(['/api/auth/session', 'GET', registro()], ['auth_placetaid_login', 'POST', res]);
    const r = await vuelta(pet(`/api/auth/placetaid/callback?state=${i.estado}&token=${TOKEN}`, { cookie: i.cookie }), ENV, n.fetchImpl);
    assert.equal(r.headers.get('location'), `${SITE}/campus.html?placetaid=${destino}`);
    assert.equal(r.headers.getSetCookie().some((c) => c.startsWith('__Host-pe_sesion=')), sesion);
  }
});
test('PlacetaID: state ajeno, bloqueado, empresa o sin DIP no tocan la base', async () => {
  const i = await ida();
  const malo = await vuelta(pet(`/api/auth/placetaid/callback?state=otro&token=${TOKEN}`, { cookie: i.cookie }), ENV, red().fetchImpl);
  assert.match(malo.headers.get('location'), /=fallo/);
  for (const p of [{ banned: true }, { accesoComo: 'empresa' }, { dip: 'x' }]) {
    const n = red(['/api/auth/session', 'GET', registro(p)]);
    const r = await vuelta(pet(`/api/auth/placetaid/callback?state=${i.estado}&token=${TOKEN}`, { cookie: i.cookie }), ENV, n.fetchImpl);
    assert.match(r.headers.get('location'), /=(rechazado|sin_dip)/); assert.equal(n.llamadas.length, 1);
  }
});
test('cuenta: pide el selector con datos del servidor y guarda el IBAN cifrado', async () => {
  const ctx = { user_id: UID, dip: DIP, token_enc: guarda(TOKEN, DIP, 'placetaid', ENV), vigente: true, selector_id: 'sol1' };
  const n = red(['auth_account_context', 'POST', [ctx]], ['/api/v1/bk/selector', 'POST', { id: 'sol1', url: 'https://one.laplaceta.org/selector/sol1' }], ['auth_selector_set', 'POST', true]);
  const r = await cuenta(pet('/api/cuenta', { method: 'POST', body: { dip: '99999999R' } }), ENV, n.fetchImpl);
  assert.equal((await r.json()).url, 'https://one.laplaceta.org/selector/sol1');
  assert.equal(n.llamadas[1].body.dip, DIP); assert.equal(n.llamadas[1].body.placetaid_token, TOKEN); assert.equal(n.llamadas[1].body.origen, SITE);
  const m = red(['auth_account_context', 'POST', [ctx]], ['/selector/sol1', 'GET', { solicitud: { estado: 'autorizada', dip: DIP, cuenta: { iban: 'PL00TEST12345678' } } }], ['auth_account_save', 'POST', true]);
  const g = await (await cuenta(pet('/api/cuenta'), ENV, m.fetchImpl)).json();
  assert.deepEqual(g, { estado: 'autorizada' });
  const a = m.llamadas[2].body;
  assert.equal(a.mascara, '••••5678'); assert.equal(abre(a.iban, UID, 'iban', ENV), 'PL00TEST12345678');
});
test('cuenta: otro origen, otro DIP o una direccion ajena se rechazan', async () => {
  assert.equal((await cuenta(pet('/api/cuenta', { method: 'POST', origin: 'https://mal.example' }), ENV, red().fetchImpl)).status, 403);
  const ctx = { user_id: UID, dip: DIP, token_enc: guarda(TOKEN, DIP, 'placetaid', ENV), vigente: true, selector_id: 'sol1' };
  const n = red(['auth_account_context', 'POST', [ctx]], ['/selector/sol1', 'GET', { solicitud: { estado: 'autorizada', dip: '99999999R', cuenta: { iban: 'PL00TEST12345678' } } }]);
  assert.equal((await cuenta(pet('/api/cuenta'), ENV, n.fetchImpl)).status, 502);
  const m = red(['auth_account_context', 'POST', [ctx]], ['/api/v1/bk/selector', 'POST', { id: 'sol1', url: 'https://mal.example/x' }]);
  assert.equal((await cuenta(pet('/api/cuenta', { method: 'POST' }), ENV, m.fetchImpl)).status, 502);
});

const reserva = (mas = {}) => [{ actor_dip: '11111111H', dip: DIP, iban_enc: guarda('PL00TEST12345678', UID, 'iban', ENV), user_id: UID, fondo: F, importe: 10, objetivo: null, intento: 1, ...mas }];
const pagar = (n) => postbecas(pet('/api/postbecas', { method: 'POST', body: { matricula: M, fondo: F, importe: 10 } }), ENV, n.fetchImpl);

const asignar = (n) => postbecas(pet('/api/postbecas', { method: 'POST', body: { accion: 'asignar', matricula: M } }), ENV, n.fetchImpl);
const inscrito = (asignado) => ['/beneficiarios?', 'GET', { beneficiarios: [{ id: B, dip: DIP, estado: 'inscrito', asignado, emitido: 0 }] }];
const asignacion = ['postbeca_assign', 'POST', reserva({ total: 30 })];
const fondos = (pago = 'manual') => ['/postbecas', 'GET', { fondos: [{ id: F, pago }] }];

test('asignar: inscribe con el total y no paga', async () => {
  const n = red(['postbeca_assigned_result', 'POST', null], asignacion, ['/beneficiarios?', 'GET', { beneficiarios: [] }], ['/beneficiarios', 'POST', { beneficiario: { id: B } }], fondos());
  assert.equal((await asignar(n)).status, 200);
  const alta = n.llamadas.find((c) => c.url.endsWith('/beneficiarios') && c.method === 'POST');
  assert.equal(alta.body.importe, 30); assert.equal(alta.body.dip_actor, '33333333P'); assert.equal(alta.body.iban, 'PL00TEST12345678');
  assert.ok(!n.llamadas.some((c) => c.url.endsWith('/emitir'))); assert.equal(n.llamadas.at(-1).body.nuevo_estado, 'asignada');
});
test('asignar: amplia solo si falta; repetido no cambia nada', async () => {
  for (const [ya, parches] of [[20, 1], [30, 0]]) {
    const n = red(['postbeca_assigned_result', 'POST', null], asignacion, inscrito(ya), [`/beneficiarios/${B}`, 'PATCH', {}], fondos());
    assert.equal((await asignar(n)).status, 200);
    assert.equal(n.llamadas.filter((c) => c.method === 'PATCH').length, parches);
  }
});
test('asignar: con un fondo que paga al asignar lo anota; sin saber como paga, no asigna', async () => {
  const n = red(['postbeca_assigned_result', 'POST', null], asignacion, inscrito(0), [`/beneficiarios/${B}`, 'PATCH', {}], fondos('al_asignar'));
  assert.equal((await asignar(n)).status, 200); assert.equal(n.llamadas.at(-1).body.modo, 'al_asignar');
  const m = red(['postbeca_assigned_result', 'POST', null], asignacion, ['/postbecas', 'GET', { fondos: [] }]);
  assert.equal((await asignar(m)).status, 422); assert.ok(!m.llamadas.some((c) => c.method === 'PATCH' || c.url.includes('/beneficiarios')));
});
test('pagar: solo emite, con clave de idempotencia; sin inscripcion se rechaza', async () => {
  const n = red(['postbeca_claim', 'POST', reserva()], inscrito(30), ['/emitir', 'POST', { emision: {} }], ['postbeca_update', 'POST', null]);
  assert.equal((await pagar(n)).status, 200);
  const e = n.llamadas.find((c) => c.url.endsWith('/emitir'));
  assert.equal(e.headers['Idempotency-Key'], `pedu-${M}-1`); assert.equal(e.headers['x-api-key'], 'clave-becas');
  assert.equal(n.llamadas.filter((c) => c.method !== 'GET' && c.url.includes('/beneficiarios')).length, 1);
  const m = red(['postbeca_claim', 'POST', reserva()], ['/beneficiarios?', 'GET', { beneficiarios: [] }], ['postbeca_update', 'POST', null]);
  assert.equal((await pagar(m)).status, 422); assert.equal(m.llamadas.at(-1).body.nuevo_estado, 'rechazada');
});
test('PostBeca: rechazo del banco queda rechazada; fallo dudoso sigue en curso', async () => {
  for (const [estadoBanco, http, estado] of [[422, 422, 'rechazada'], [500, 502, 'procesando'], [429, 502, 'procesando']]) {
    const n = red(['postbeca_claim', 'POST', reserva({ objetivo: 10 })], ['/beneficiarios?', 'GET', { beneficiarios: [{ id: B, dip: DIP, estado: 'inscrito', asignado: 10, emitido: 0 }] }],
      ['/emitir', 'POST', { error: 'no' }, estadoBanco], ['postbeca_update', 'POST', null]);
    assert.equal((await pagar(n)).status, http);
    assert.equal(n.llamadas.at(-1).body.nuevo_estado, estado);
  }
});
test('PostBecas: sin permiso, con otro origen o con datos raros no se llama al banco', async () => {
  const n = red(['postbeca_list', 'POST', { code: '42501', message: 'Solo administracion' }, 403]);
  assert.equal((await postbecas(pet('/api/postbecas'), ENV, n.fetchImpl)).status, 403);
  assert.equal(n.llamadas.length, 1);
  assert.equal((await postbecas(pet('/api/postbecas', { method: 'POST', origin: 'https://mal.example' }), ENV, red().fetchImpl)).status, 403);
  for (const importe of [0, -1, 1.001, '10']) assert.equal((await postbecas(pet('/api/postbecas', { method: 'POST', body: { matricula: M, fondo: F, importe } }), ENV, red().fetchImpl)).status, 400);
});

test('viernes: exige el secreto, solo ese dia y solo fondos que pagan al asignar', async () => {
  const env = { ...ENV, CRON_SECRET: 'c'.repeat(20) }, viern = () => Date.parse('2026-12-04T09:00:00Z');
  const cron = (auth = `Bearer ${env.CRON_SECRET}`) => new Request(`${SITE}/api/cron/postbecas`, { headers: { authorization: auth } });
  assert.equal((await viernes(cron('Bearer mal'), env, red().fetchImpl, viern)).status, 401);
  assert.equal((await (await viernes(cron(), env, red().fetchImpl, () => Date.parse('2026-12-03T09:00:00Z'))).json()).omitido, 'solo_viernes');
  const otro = '30000000-0000-0000-0000-000000000002';
  const n = red(['postbeca_cron_list', 'POST', [{ enrollment_id: M, fondo: F }, { enrollment_id: M, fondo: otro }]], ['postbeca_cron_assign', 'POST', reserva({ total: 30 })], ['postbeca_cron_result', 'POST', null],
    ['/beneficiarios?', 'GET', { beneficiarios: [] }], ['/beneficiarios', 'POST', { beneficiario: { id: B } }], ['/postbecas', 'GET', { fondos: [{ id: F, estado: 'abierto', pago: 'al_asignar' }, { id: otro, estado: 'abierto', pago: 'manual' }] }]);
  assert.deepEqual(await (await viernes(cron(), env, n.fetchImpl, viern)).json(), { pagadas: 1, fallidas: 0, sin_autopago: 1, aplazadas: 0 });
  assert.equal(n.llamadas.at(-1).body.modo, 'al_asignar');
});

test('PostBecas: sin responsable no funciona y el responsable no cobra', async () => {
  const peticion = () => pet('/api/postbecas', { method: 'POST', body: { accion: 'asignar', matricula: M } });
  assert.equal((await postbecas(peticion(), { ...ENV, RESPONSABLE_DIP: '' }, red().fetchImpl)).status, 503);
  const n = red(['postbeca_assign', 'POST', reserva({ dip: ENV.RESPONSABLE_DIP, total: 10 })], ['postbeca_assigned_result', 'POST', null]);
  assert.equal((await postbecas(peticion(), ENV, n.fetchImpl)).status, 422);
  assert.ok(n.llamadas.every((l) => !l.url.includes('/api/v1/bk/')));
});
