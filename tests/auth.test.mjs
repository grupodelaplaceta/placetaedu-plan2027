import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac, generateKeyPairSync, verify, createHash } from 'node:crypto';
import { firmaToken, sha256 } from '../api/_lib/auth/comun.mjs';
import { handle as google } from '../api/_lib/rutas/auth/google.mjs';
import { handle as callback } from '../api/_lib/rutas/auth/callback.mjs';
import { handle as sesion } from '../api/_lib/rutas/auth/sesion.mjs';

const SITE = 'https://edu.example.org', UID = '123e4567-e89b-12d3-a456-426614174000';
const ENV = { PUBLIC_SITE_URL: SITE, GOOGLE_CLIENT_ID: 'cid', GOOGLE_CLIENT_SECRET: 'sec', PUBLIC_SUPABASE_URL: 'https://abc.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'srv', SUPABASE_JWT_SECRET: 'x'.repeat(40) };
const pet = (ruta, init) => new Request(SITE + ruta, init);
const parte = (t, i) => JSON.parse(Buffer.from(t.split('.')[i], 'base64url'));
const json = (b, s = 200) => new Response(JSON.stringify(b), { status: s });

async function inicia(q = '') {
  const r = await google(pet(`/api/auth/google${q}`), ENV);
  const u = new URL(r.headers.get('location')), c = r.headers.getSetCookie()[0];
  return { r, u, cookie: c.split(';')[0], c };
}
function red(cambios = {}, nonce) {
  const llamadas = [];
  const idt = `a.${Buffer.from(JSON.stringify({ iss: 'https://accounts.google.com', aud: 'cid', nonce, exp: Date.now() / 1000 + 60, sub: 'g1', email: 'a@example.org', email_verified: true, name: 'Ana', ...cambios })).toString('base64url')}.b`;
  return { llamadas, fetchImpl: async (u, i) => { llamadas.push([String(u), i]); return String(u).includes('oauth2') ? json({ id_token: idt }) : json(UID); } };
}

test('inicio: PKCE, state y nonce; cookie HttpOnly, Secure y Lax', async () => {
  const { r, u, c } = await inicia('?curso=redes-basicas');
  assert.equal(r.status, 303); assert.equal(u.searchParams.get('redirect_uri'), `${SITE}/api/auth/callback`);
  const [estado, nonce, v, curso] = c.split(';')[0].split('=')[1].split('.');
  assert.equal(u.searchParams.get('state'), estado); assert.equal(u.searchParams.get('nonce'), nonce); assert.equal(curso, 'redes-basicas');
  assert.equal(u.searchParams.get('code_challenge'), createHash('sha256').update(v).digest('base64url'));
  for (const s of ['__Host-pe_oauth=', 'HttpOnly', 'Secure', 'SameSite=Lax', 'Path=/']) assert.ok(c.includes(s), s);
});
test('sin configurar, o con un sitio http que no sea local, no hay acceso', async () => {
  assert.equal((await google(pet('/api/auth/google'), {})).status, 503);
  assert.equal((await google(pet('/api/auth/google'), { ...ENV, PUBLIC_SITE_URL: 'http://edu.example.org' })).status, 503);
});
test('vuelta correcta: abre sesion guardando solo el resumen del token', async () => {
  const i = await inicia('?curso=redes-basicas'), n = red({}, i.u.searchParams.get('nonce'));
  const r = await callback(pet(`/api/auth/callback?code=c&state=${i.u.searchParams.get('state')}`, { headers: { cookie: i.cookie } }), ENV, n.fetchImpl);
  assert.equal(r.headers.get('location'), `${SITE}/campus.html?curso=redes-basicas`);
  const s = r.headers.getSetCookie().find((x) => x.startsWith('__Host-pe_sesion='));
  const token = s.split(';')[0].split('=')[1], args = JSON.parse(n.llamadas[1][1].body);
  assert.equal(args.hash, sha256(token)); assert.ok(!n.llamadas[1][1].body.includes(token)); assert.match(s, /HttpOnly/);
});
test('state ajeno, sin cookie, nonce, audiencia o correo sin verificar: no hay sesion', async () => {
  const i = await inicia(), estado = i.u.searchParams.get('state'), nonce = i.u.searchParams.get('nonce');
  const casos = [['otro', i.cookie, {}], [estado, '', {}], [estado, i.cookie, { nonce: 'x' }], [estado, i.cookie, { aud: 'x' }], [estado, i.cookie, { iss: 'x' }], [estado, i.cookie, { exp: 1 }], [estado, i.cookie, { email_verified: false }]];
  for (const [st, ck, cambios] of casos) {
    const n = red(cambios, nonce);
    const r = await callback(pet(`/api/auth/callback?code=c&state=${st}`, { headers: { cookie: ck } }), ENV, n.fetchImpl);
    assert.match(r.headers.get('location'), /\/campus\.html\?error=acceso&paso=(inicio|identidad)$/);
    assert.ok(!n.llamadas.some(([u]) => u.includes('rpc')));
  }
});
test('sesion: sin cookie 401; con cookie valida devuelve un token corto para esa persona', async () => {
  const f = async () => json([{ user_id: UID, email: 'a@example.org', name: 'Ana' }]);
  assert.equal((await sesion(pet('/api/auth/sesion'), ENV, f)).status, 401);
  const r = await sesion(pet('/api/auth/sesion', { headers: { cookie: `__Host-pe_sesion=${'a'.repeat(43)}` } }), ENV, f);
  const d = await r.json(), c = parte(d.access_token, 1);
  assert.equal(c.sub, UID); assert.equal(c.role, 'authenticated'); assert.equal(c.exp - c.iat, 600); assert.equal(r.headers.get('cache-control'), 'no-store');
  const vacia = await sesion(pet('/api/auth/sesion', { headers: { cookie: `__Host-pe_sesion=${'a'.repeat(43)}` } }), ENV, async () => json([]));
  assert.equal(vacia.status, 401); assert.match(vacia.headers.getSetCookie()[0], /Max-Age=0/);
});
test('cerrar sesion exige el origen propio', async () => {
  const llamadas = [], f = async (u) => { llamadas.push(u); return new Response('', { status: 200 }); };
  const cab = (origin) => ({ method: 'POST', headers: { cookie: `__Host-pe_sesion=${'a'.repeat(43)}`, ...(origin ? { origin } : {}) } });
  for (const o of [null, 'https://malo.example.org']) assert.equal((await sesion(pet('/api/auth/sesion', cab(o)), ENV, f)).status, 403);
  assert.equal(llamadas.length, 0);
  assert.equal((await sesion(pet('/api/auth/sesion', cab(SITE)), ENV, f)).status, 200); assert.match(llamadas[0], /auth_logout/);
});
test('firma HS256 y ES256 verificables', () => {
  const h = firmaToken(UID, ENV), [a, b, s] = h.split('.');
  assert.equal(createHmac('sha256', ENV.SUPABASE_JWT_SECRET).update(`${a}.${b}`).digest('base64url'), s); assert.equal(parte(h, 0).kid, undefined);
  const k = generateKeyPairSync('ec', { namedCurve: 'P-256' });
  const e = firmaToken(UID, { SUPABASE_JWT_PRIVATE_JWK: JSON.stringify({ ...k.privateKey.export({ format: 'jwk' }), kid: 'k1' }) }), [x, y, z] = e.split('.');
  assert.ok(verify('sha256', Buffer.from(`${x}.${y}`), { key: k.publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(z, 'base64url'))); assert.equal(parte(e, 0).kid, 'k1');
  assert.throws(() => firmaToken(UID, {}));
});

test('las claves nuevas de Supabase no se envian como token', async () => {
  let h; const f = async (u, i) => { h = i.headers; return json([]); };
  await sesion(pet('/api/auth/sesion', { headers: { cookie: `__Host-pe_sesion=${'a'.repeat(43)}` } }), { ...ENV, SUPABASE_SERVICE_ROLE_KEY: 'sb_secret_ficticia' }, f);
  assert.equal(h.apikey, 'sb_secret_ficticia'); assert.equal(h.Authorization, undefined);
});

test('si falla la base, se indica el paso sin exponer el detalle', async () => {
  const i = await inicia(), n = red({}, i.u.searchParams.get('nonce')), registro = [], original = console.error;
  console.error = (m) => registro.push(m);
  try {
    const r = await callback(pet(`/api/auth/callback?code=c&state=${i.u.searchParams.get('state')}`, { headers: { cookie: i.cookie } }), ENV,
      async (u, o) => (String(u).includes('/rpc/') ? json({ code: 'PGRST106', message: 'esquema no expuesto' }, 406) : n.fetchImpl(u, o)));
    assert.equal(r.headers.get('location'), `${SITE}/campus.html?error=acceso&paso=base`);
    assert.match(registro[0], /PGRST106 esquema no expuesto/); assert.ok(!registro[0].includes('sec'));
  } finally { console.error = original; }
});
