import { test } from 'node:test';
import assert from 'node:assert/strict';
import { handle as inicio } from '../api/_lib/rutas/auth/placetaid.mjs';
import { handle as vuelta } from '../api/_lib/rutas/auth/placetaid/callback.mjs';
import { handle as cuenta } from '../api/cuenta.mjs';
import { handle as postbecas, sincroniza } from '../api/postbecas.mjs';
import { handle as diario } from '../api/cron/postbecas.mjs';
import { abre, guarda } from '../api/_lib/placeta/comun.mjs';

const SITE = 'https://edu.example.org', UID = '123e4567-e89b-12d3-a456-426614174000', DIP = '00000000T';
const M = '20000000-0000-0000-0000-000000000001', F = '30000000-0000-0000-0000-000000000001', B = '40000000-0000-0000-0000-000000000001';
const ENV = { RESPONSABLE_DIP: '33333333P', PUBLIC_SITE_URL: SITE, GOOGLE_CLIENT_ID: 'cid', GOOGLE_CLIENT_SECRET: 'sec', PUBLIC_SUPABASE_URL: 'https://abc.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'srv', SUPABASE_JWT_SECRET: 'x'.repeat(40),
  MFA_SECRET_KEY: 'm'.repeat(40), PLACETAID_CLIENT_ID: 'app', PLACETAID_CLIENT_SECRET: 'secreto-app', PLACETAONE_API_KEY: 'clave-selector', POSTBECAS_API_KEY: 'clave-becas' };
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
const canje = (mas = {}) => ({ login_correct: true, claims: { dip: DIP, ...mas } });
const CODIGO = 'c'.repeat(43);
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
test('PlacetaID: canjea el codigo en el servidor y vincula el DIP que responde PlacetaID', async () => {
  const i = await ida('vincular'), n = red(['/api/public/exchange', 'POST', canje()], ['auth_placetaid_link', 'POST', 'ok']);
  const r = await vuelta(pet(`/api/auth/placetaid/callback?state=${i.estado}&code=${CODIGO}&dip=99999999R`, { cookie: i.cookie }), ENV, n.fetchImpl);
  assert.equal(r.headers.get('location'), `${SITE}/campus.html?placetaid=ok#cuenta`);
  assert.equal(n.llamadas[0].url, 'https://placetaid-web-plan2027.vercel.app/api/public/exchange');
  assert.deepEqual(n.llamadas[0].body, { client_id: 'app', client_secret: 'secreto-app', code: CODIGO, redirect_uri: `${SITE}/api/auth/placetaid/callback` });
  const a = n.llamadas[1].body;
  assert.equal(a.nuevo_dip, DIP); assert.equal(abre(a.token, DIP, 'placetaid', ENV), 'v27');
});
test('PlacetaID: guarda cifrado el comprobante de identidad para el selector', async () => {
  const i = await ida('vincular'), n = red(['/api/public/exchange', 'POST', { ...canje(), identity_proof: 'plidp.abc.def', identity_proof_expires_at: '2999-01-01T00:00:00Z' }], ['auth_placetaid_link', 'POST', 'ok']);
  await vuelta(pet(`/api/auth/placetaid/callback?state=${i.estado}&code=${CODIGO}`, { cookie: i.cookie }), ENV, n.fetchImpl);
  const a = n.llamadas[1].body;
  assert.equal(abre(a.token, DIP, 'placetaid', ENV), 'plidp.abc.def'); assert.ok(Date.parse(a.caduca) > Date.now() && Date.parse(a.caduca) <= Date.now() + 864e5 + 1000);
});
test('PlacetaID: entra solo si el DIP esta vinculado', async () => {
  for (const [res, destino, sesion] of [[true, 'dentro', true], [false, 'sin_vincular', false]]) {
    const i = await ida(), n = red(['/api/public/exchange', 'POST', canje()], ['auth_placetaid_login', 'POST', res]);
    const r = await vuelta(pet(`/api/auth/placetaid/callback?state=${i.estado}&code=${CODIGO}`, { cookie: i.cookie }), ENV, n.fetchImpl);
    assert.equal(r.headers.get('location'), `${SITE}/campus.html?placetaid=${destino}`);
    assert.equal(r.headers.getSetCookie().some((c) => c.startsWith('__Host-pe_sesion=')), sesion);
  }
});
test('PlacetaID: state ajeno, sin codigo, canje rechazado o sin DIP no tocan la base', async () => {
  const i = await ida(), va = (q, n = red()) => vuelta(pet(`/api/auth/placetaid/callback?${q}`, { cookie: i.cookie }), ENV, n.fetchImpl).then((r) => r.headers.get('location'));
  assert.match(await va(`state=otro&code=${CODIGO}`), /=otro_state/);
  assert.match(await va(`state=${i.estado}`), /=sin_codigo/);
  for (const [respuesta, estado, motivo] of [[{ error: 'INVALID_CLIENT' }, 401, 'clave'], [{ error: 'INVALID_OR_EXPIRED_CODE' }, 400, 'caducado'], [{}, 503, 'sin_comprobar'], [{ login_correct: false }, 200, 'rechazado'], [canje({ dip: 'x' }), 200, 'sin_dip']]) {
    const n = red(['/api/public/exchange', 'POST', respuesta, estado]);
    assert.ok((await va(`state=${i.estado}&code=${CODIGO}`, n)).includes(`=${motivo}`), motivo); assert.equal(n.llamadas.length, 1);
  }
});
test('cuenta: sin comprobante de identidad no se llama al selector', async () => {
  const n = red(['auth_account_context', 'POST', [{ user_id: UID, dip: DIP, token_enc: guarda('v27', DIP, 'placetaid', ENV), vigente: false, selector_id: null }]]);
  const r = await cuenta(pet('/api/cuenta', { method: 'POST', body: {} }), ENV, n.fetchImpl);
  assert.deepEqual([r.status, (await r.json()).error, n.llamadas.length], [409, 'selector_incompatible', 1]);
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

const trabajo = (mas = {}) => ({ enrollment_id: M, user_id: UID, dip: DIP, iban_enc: guarda('PL00TEST12345678', UID, 'iban', ENV), fondo: F, maximo: 300, ganado: 100, completo: false, abandono: false, compartido: false, ...mas });
const abierto = (mas = {}) => ['/postbecas', 'GET', { fondos: [{ id: F, estado: 'abierto', pago: 'manual', caduca: '2027-08-31', ...mas }] }];
const inscrito = (asignado = 300) => ['/beneficiarios?', 'GET', { beneficiarios: [{ id: B, dip: DIP, estado: 'inscrito', asignado, emitido: 0 }] }];
const ficha = (emitido = 0, programadas = []) => [`/beneficiarios/${B}`, 'GET', { beneficiario: { id: B, asignado: 300, emitido, programadas } }];
const prog = (importe, estado = 'pendiente') => ({ id: '50000000-0000-0000-0000-000000000001', importe, fecha: '2026-12-04', estado });
const lunes = () => Date.parse('2026-11-30T10:00:00Z');
async function pasa(t, ...reglas) {
  const n = red(['postbeca_sync_result', 'POST', null], ...reglas);
  const r = await sincroniza(ENV, n.fetchImpl, [trabajo(t)], lunes);
  return { ...r, n, emitidas: n.llamadas.filter((c) => c.url.endsWith('/emitir')), anotado: n.llamadas.at(-1).body };
}

test('al empezar se inscribe con el maximo y no se paga', async () => {
  const x = await pasa({ ganado: 0 }, ['/beneficiarios?', 'GET', { beneficiarios: [] }], ['/beneficiarios', 'POST', { beneficiario: { id: B } }], ficha(), abierto());
  const alta = x.n.llamadas.find((c) => c.method === 'POST' && c.url.endsWith('/beneficiarios'));
  assert.equal(alta.body.importe, 300); assert.equal(alta.body.dip_actor, '33333333P'); assert.equal(alta.body.iban, 'PL00TEST12345678');
  assert.equal(x.emitidas.length, 0); assert.equal(x.anotado.nuevo_estado, 'ok'); assert.equal(x.anotado.nuevo_fondo, F);
});
test('modulo aprobado: se paga al momento lo que falta, sin esperar al viernes', async () => {
  const x = await pasa({ ganado: 150 }, inscrito(), ficha(60), ['/emitir', 'POST', {}], abierto());
  assert.equal(x.emitidas.length, 1); assert.equal(x.emitidas[0].body.importe, 90); assert.equal(x.emitidas[0].body.fecha, undefined);
  assert.match(x.emitidas[0].headers['Idempotency-Key'], /^[A-Za-z0-9_-]{8,80}$/);
  assert.equal(x.anotado.nuevo_pagado, 150); assert.equal(x.anotado.nuevo_programado, 0); assert.equal(x.anotado.nueva_fecha, null);
  const y = await pasa({ ganado: 150 }, inscrito(), ficha(150), abierto());
  assert.equal(y.emitidas.length, 0);   // repetir no paga dos veces
});
test('pago de un viernes que quedo programado: se cancela y se paga ya', async () => {
  const x = await pasa({ ganado: 150 }, inscrito(), ficha(60, [prog(40)]), ['/programadas/', 'DELETE', {}], ['/emitir', 'POST', {}], abierto());
  assert.equal(x.n.llamadas.filter((c) => c.method === 'DELETE').length, 1);
  assert.equal(x.emitidas[0].body.importe, 90); assert.equal(x.anotado.nuevo_pagado, 150); assert.equal(x.anotado.nuevo_programado, 0);
});
test('curso acabado: paga el resto al momento', async () => {
  const x = await pasa({ ganado: 300, completo: true }, inscrito(), ficha(60), ['/emitir', 'POST', {}], abierto());
  assert.equal(x.emitidas[0].body.importe, 240); assert.equal(x.emitidas[0].body.fecha, undefined);
  assert.equal(x.anotado.nuevo_pagado, 300);
});
test('aprobado que baja (examen anulado): no se paga nada mas', async () => {
  const x = await pasa({ ganado: 40 }, inscrito(), ficha(60), abierto());
  assert.equal(x.emitidas.length, 0); assert.equal(x.anotado.nuevo_pagado, 60);
});
test('abandono: solo baja', async () => {
  const x = await pasa({ abandono: true }, inscrito(), [`/beneficiarios/${B}`, 'DELETE', {}], abierto());
  assert.equal(x.emitidas.length, 0); assert.equal(x.anotado.nuevo_estado, 'baja');
});
test('fondo no valido o compartido: rechazada sin escribir en el banco', async () => {
  for (const [t, fondo] of [[{}, { pago: 'al_asignar' }], [{}, { estado: 'cerrado' }], [{}, { caducado: true }], [{ compartido: true }, {}]]) {
    const x = await pasa(t, inscrito(), abierto(fondo));
    assert.equal(x.anotado.nuevo_estado, 'rechazada'); assert.ok(x.n.llamadas.every((c) => !c.url.includes('/api/v1/bk/') || c.method === 'GET'));
  }
});
test('quien firma ante el banco tambien cobra: la decision es de Placeta One', async () => {
  const x = await pasa({ dip: '33333333P', ganado: 150 }, ['/beneficiarios?', 'GET', { beneficiarios: [{ id: B, dip: '33333333P', estado: 'inscrito', asignado: 300, emitido: 0 }] }], ficha(60), ['/emitir', 'POST', {}], abierto());
  assert.equal(x.anotado.nuevo_estado, 'ok'); assert.equal(x.emitidas[0].body.importe, 90);
});
test('rechazo del banco o fallo dudoso', async () => {
  for (const [http, estado] of [[422, 'rechazada'], [500, 'pendiente'], [429, 'pendiente']]) {
    const x = await pasa({}, inscrito(), ficha(), ['/emitir', 'POST', { error: 'no' }, http], abierto());
    assert.equal(x.anotado.nuevo_estado, estado); assert.equal(x.anotado.nuevo_pagado, null);
  }
});
test('PostBecas: sin permiso, con otro origen, sin responsable o con datos raros no se llama al banco', async () => {
  const n = red(['postbeca_panel', 'POST', { code: '42501', message: 'Solo administracion' }, 403]);
  assert.equal((await postbecas(pet('/api/postbecas'), ENV, n.fetchImpl)).status, 403); assert.equal(n.llamadas.length, 1);
  const peticion = (body, origin) => pet('/api/postbecas', { method: 'POST', body, origin });
  assert.equal((await postbecas(peticion({}, 'https://mal.example'), ENV, red().fetchImpl)).status, 403);
  assert.equal((await postbecas(peticion({ accion: 'sincronizar' }), { ...ENV, RESPONSABLE_DIP: '' }, red().fetchImpl)).status, 503);
  for (const body of [{}, { accion: 'asignar' }, { accion: 'sincronizar', matricula: 'x' }, { accion: 'auto', activo: 1 }]) assert.equal((await postbecas(peticion(body), ENV, red().fetchImpl)).status, 400);
});
test('la persona solo pone al dia lo suyo y no recibe datos', async () => {
  const n = red(['postbeca_sync_own', 'POST', []]);
  const r = await postbecas(pet('/api/postbecas', { method: 'POST', body: { accion: 'sincronizar', importe: 999 } }), ENV, n.fetchImpl);
  assert.deepEqual(await r.json(), { ok: true }); assert.deepEqual(Object.keys(n.llamadas[0].body), ['hash']);
});
test('diario: exige el secreto y procesa lo pendiente', async () => {
  const env = { ...ENV, CRON_SECRET: 'c'.repeat(20) };
  const cron = (auth = `Bearer ${env.CRON_SECRET}`) => new Request(`${SITE}/api/cron/postbecas`, { headers: { authorization: auth } });
  assert.equal((await diario(cron('Bearer mal'), env, red().fetchImpl)).status, 401);
  const n = red(['postbeca_sync_cron', 'POST', []]);
  assert.deepEqual(await (await diario(cron(), env, n.fetchImpl)).json(), { hechas: 0, rechazadas: 0, pendientes: 0, aplazadas: 0 });
});
test('cuenta Joven: el selector solo ofrece esa y se guarda con su tipo', async () => {
  const ctx = { user_id: UID, dip: DIP, token_enc: guarda(TOKEN, DIP, 'placetaid', ENV), vigente: true, selector_id: 'sol1' };
  const n = red(['auth_account_context', 'POST', [ctx]], ['/api/v1/bk/selector', 'POST', { id: 'sol1', url: 'https://one.laplaceta.org/selector/sol1' }], ['auth_selector_set', 'POST', true]);
  await cuenta(pet('/api/cuenta', { method: 'POST', body: { tipo: 'joven' } }), ENV, n.fetchImpl);
  assert.deepEqual(n.llamadas[1].body.tipos, ['joven']); assert.equal(n.llamadas[2].body.joven, true);
  const autorizada = { solicitud: { estado: 'autorizada', dip: DIP, cuenta: { iban: 'PL00TEST12345678', tipo: 'joven' } } };
  const m = red(['auth_account_context', 'POST', [ctx]], ['/selector/sol1', 'GET', autorizada], ['auth_account_save', 'POST', true]);
  assert.equal((await cuenta(pet('/api/cuenta'), ENV, m.fetchImpl)).status, 200); assert.equal(m.llamadas[2].body.tipo, 'joven');
  const x = red(['auth_account_context', 'POST', [ctx]], ['/selector/sol1', 'GET', autorizada], ['auth_account_save', 'POST', false]);
  assert.equal((await cuenta(pet('/api/cuenta'), ENV, x.fetchImpl)).status, 409);
});
test('inscrita con otra cuenta: baja y alta en la que corresponde antes de pagar', async () => {
  const otra = ['/beneficiarios?', 'GET', { beneficiarios: [{ id: B, dip: DIP, estado: 'inscrito', asignado: 300, emitido: 60, iban: 'PL00 OTRA 0000 0000' }] }];
  const x = await pasa({ ganado: 150 }, otra, [`/beneficiarios/${B}`, 'DELETE', {}], ['/emitir', 'POST', {}], ['/beneficiarios', 'POST', { beneficiario: { id: B } }], ficha(60), abierto());
  const orden = x.n.llamadas.filter((c) => c.method !== 'GET' && c.url.includes('/api/v1/bk/')).map((c) => `${c.method} ${c.url.split('/').at(-1)}`);
  assert.deepEqual(orden, [`DELETE ${B}`, 'POST beneficiarios', 'POST emitir']);
  assert.equal(x.n.llamadas.find((c) => c.url.endsWith('/beneficiarios') && c.method === 'POST').body.iban, 'PL00TEST12345678');
});
test('administracion: si la matricula no entra en los pagos, dice el motivo concreto', async () => {
  const motivo = 'Esta matrícula es de quien activó los pagos, y quien los gestiona no puede cobrarlos.';
  const n = red(['postbeca_sync_admin', 'POST', []], ['postbeca_motivo', 'POST', motivo]);
  const r = await postbecas(pet('/api/postbecas', { method: 'POST', body: { accion: 'sincronizar', matricula: M } }), ENV, n.fetchImpl);
  assert.equal(r.status, 422); assert.equal((await r.json()).detalle, motivo);
  const viejo = red(['postbeca_sync_admin', 'POST', []], ['postbeca_motivo', 'POST', { message: 'no existe' }, 404]);
  const v = await postbecas(pet('/api/postbecas', { method: 'POST', body: { accion: 'sincronizar', matricula: M } }), ENV, viejo.fetchImpl);
  assert.match((await v.json()).detalle, /No hay nada que hacer/);
});
