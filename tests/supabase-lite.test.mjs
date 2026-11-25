import { test } from 'node:test';
import assert from 'node:assert/strict';
import { b64url, verificador, retoS256, createClient, ApiError } from '../src/js/supabase-lite.js';

const memoria = () => { const m = new Map(); return { getItem: (k) => m.get(k) ?? null, setItem: (k, v) => m.set(k, v), removeItem: (k) => m.delete(k), _m: m }; };
const resp = (cuerpo, status = 200) => new Response(JSON.stringify(cuerpo), { status });

test('PKCE S256: vector de prueba de la RFC 7636', async () => {
  assert.equal(await retoS256('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'), 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM');
});
test('el verificador es aleatorio, largo y base64url', () => {
  const a = verificador(), b = verificador();
  assert.notEqual(a, b); assert.ok(a.length >= 43); assert.match(a, /^[A-Za-z0-9_-]+$/);
  assert.equal(b64url(new Uint8Array([251, 255])), '-_8');
});
test('configuracion no valida: sin https o sin clave', () => {
  assert.throws(() => createClient({ url: 'http://x.supabase.co', anonKey: 'k' }));
  assert.throws(() => createClient({ url: 'https://x.supabase.co' }));
});
test('url de OAuth: parametros PKCE y verificador solo en almacenamiento de sesion', async () => {
  const st = memoria(), c = createClient({ url: 'https://abc.supabase.co', anonKey: 'anon', storage: st });
  const u = new URL(await c.urlOAuth('google', 'https://edu.example.org/acceder.html'));
  assert.equal(u.origin + u.pathname, 'https://abc.supabase.co/auth/v1/authorize');
  assert.equal(u.searchParams.get('provider'), 'google'); assert.equal(u.searchParams.get('code_challenge_method'), 's256');
  assert.equal(u.searchParams.get('code_challenge'), await retoS256(st.getItem('pkce_verifier')));
  await assert.rejects(() => c.urlOAuth('x y', 'https://a'));
});
test('canje del codigo: usa y borra el verificador, guarda la sesion en memoria y no en el almacenamiento', async () => {
  const st = memoria(); let peticion;
  const c = createClient({ url: 'https://abc.supabase.co', anonKey: 'anon', storage: st, fetchImpl: async (u, i) => { peticion = [u, i]; return resp({ access_token: 'AT', refresh_token: 'RT', expires_in: 3600, user: { email: 'a@b.c' } }); } });
  await c.urlOAuth('google', 'https://edu.example.org/acceder.html');
  const v = st.getItem('pkce_verifier');
  const s = await c.canjeaCodigo('CODIGO');
  assert.equal(peticion[0], 'https://abc.supabase.co/auth/v1/token?grant_type=pkce');
  assert.deepEqual(JSON.parse(peticion[1].body), { auth_code: 'CODIGO', code_verifier: v });
  assert.equal(s.access_token, 'AT'); assert.equal(st.getItem('pkce_verifier'), null);
  assert.ok(![...st._m.values()].some((x) => String(x).includes('AT') || String(x).includes('RT')), 'los tokens no deben persistirse');
  await assert.rejects(() => c.canjeaCodigo('OTRO'), /verificador/);
});
test('rpc y select usan la clave anon sin sesion y el token con sesion', async () => {
  const visto = [];
  const c = createClient({ url: 'https://abc.supabase.co', anonKey: 'anon', storage: memoria(), fetchImpl: async (u, i) => { visto.push([u, i.headers]); return resp(u.includes('/token') ? { access_token: 'AT', refresh_token: 'R' } : [{ ok: 1 }]); } });
  assert.deepEqual(await c.rpc('pathways_public', { aud: 'public' }), [{ ok: 1 }]);
  assert.equal(visto[0][1].Authorization, 'Bearer anon');
  await c.urlOAuth('google', 'https://a'); await c.canjeaCodigo('c');
  await c.select('notifications', 'select=*&order=created_at.desc');
  assert.equal(visto.at(-1)[1].Authorization, 'Bearer AT'); assert.equal(visto.at(-1)[0], 'https://abc.supabase.co/rest/v1/notifications?select=*&order=created_at.desc');
});
test('errores del servicio como ApiError y nombres no validos rechazados', async () => {
  const c = createClient({ url: 'https://abc.supabase.co', anonKey: 'anon', storage: memoria(), fetchImpl: async () => resp({ message: 'No autorizado' }, 401) });
  await assert.rejects(() => c.rpc('admin_set_setting', {}), (e) => e instanceof ApiError && e.status === 401 && e.message === 'No autorizado');
  assert.throws(() => c.rpc('a;drop table x'), /no valido/); assert.throws(() => c.select('../auth'), /no valido/);
});
