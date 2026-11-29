import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createClient, ApiError } from '../src/js/supabase-lite.js';

const resp = (cuerpo, status = 200) => new Response(JSON.stringify(cuerpo), { status });

test('configuracion no valida: sin https o sin clave', () => {
  assert.throws(() => createClient({ url: 'http://x.supabase.co', anonKey: 'k' }));
  assert.throws(() => createClient({ url: 'https://x.supabase.co' }));
});
const SES = { user: { id: 'u1' }, access_token: 'AT', expires_in: 600 };
test('rpc y select usan la clave anon sin sesion y el token con sesion', async () => {
  const visto = [];
  const c = createClient({ url: 'https://abc.supabase.co', anonKey: 'anon', fetchImpl: async (u, i) => { visto.push([u, i.headers]); return resp(u === '/api/auth/sesion' ? SES : [{ ok: 1 }]); } });
  assert.deepEqual(await c.rpc('pathways_public', { aud: 'public' }), [{ ok: 1 }]);
  assert.equal(visto[0][1].Authorization, 'Bearer anon');
  assert.equal((await c.sesion()).user.id, 'u1');
  await c.select('notifications', 'select=*&order=created_at.desc');
  assert.equal(visto.at(-1)[1].Authorization, 'Bearer AT'); assert.equal(visto.at(-1)[0], 'https://abc.supabase.co/rest/v1/notifications?select=*&order=created_at.desc');
});
test('el token a punto de caducar se renueva antes de pedir datos; sin sesion no se piden', async () => {
  let n = 0, viva = true; const visto = [];
  const c = createClient({ url: 'https://abc.supabase.co', anonKey: 'anon', fetchImpl: async (u, i) => { visto.push([u, i.headers?.Authorization]); if (u !== '/api/auth/sesion') return resp([]); return viva ? resp({ ...SES, access_token: `AT${++n}`, expires_in: n === 1 ? 5 : 600 }) : resp({ error: 'sin_sesion' }, 401); } });
  await c.sesion(); await c.select('courses');
  assert.equal(visto.at(-1)[1], 'Bearer AT2');
  viva = false; assert.equal(await c.sesion(), null); assert.equal(c.session, null);
});
test('una clave publicable no se envia como token', async () => {
  let h; const c = createClient({ url: 'https://abc.supabase.co', anonKey: 'sb_publishable_x', fetchImpl: async (u, i) => { h = i.headers; return resp([]); } });
  await c.select('courses'); assert.equal(h.apikey, 'sb_publishable_x'); assert.equal(h.Authorization, undefined);
});
test('errores del servicio como ApiError y nombres no validos rechazados', async () => {
  const c = createClient({ url: 'https://abc.supabase.co', anonKey: 'anon', fetchImpl: async () => resp({ message: 'No autorizado' }, 401) });
  await assert.rejects(() => c.rpc('admin_set_setting', {}), (e) => e instanceof ApiError && e.status === 401 && e.message === 'No autorizado');
  assert.throws(() => c.rpc('a;drop table x'), /no valido/); assert.throws(() => c.select('../auth'), /no valido/);
});
