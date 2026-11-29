import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { genera } from '../scripts/gen-compartida.mjs';
import { cabecerasServidor, cabecerasPublicas, servidorConfigurado } from '../api/_lib/supabase.mjs';
import { firmaToken } from '../api/_lib/auth/comun.mjs';
import { createClient } from '../src/js/supabase-lite.js';

const ENV = { PUBLIC_SUPABASE_URL: 'https://abc.supabase.co', PUBLIC_SUPABASE_ANON_KEY: 'sb_publishable_x', PUBLIC_SUPABASE_SCHEMA: 'placetaedu', SUPABASE_JWT_SECRET: 'x'.repeat(40), SUPABASE_SERVICE_ROLE_KEY: 'sb_secret_no_usar' };
const datos = (t) => JSON.parse(Buffer.from(t.split('.')[1], 'base64url'));

test('el archivo de instalacion compartida esta al dia', () => {
  assert.equal(readFileSync(new URL('../supabase/compartida/instalar.sql', import.meta.url), 'utf8'), genera());
});
test('base compartida: el servidor usa su rol limitado y nunca la clave secreta', () => {
  const h = cabecerasServidor(ENV);
  assert.equal(h.apikey, 'sb_publishable_x'); assert.equal(datos(h.Authorization.slice(7)).role, 'edu_server'); assert.equal(h['Content-Profile'], 'placetaedu');
  assert.ok(!JSON.stringify(h).includes('sb_secret'));
  assert.equal(servidorConfigurado({ ...ENV, SUPABASE_SERVICE_ROLE_KEY: '' }), true);
  assert.equal(datos(firmaToken('u', ENV)).role, 'edu_user'); assert.equal(cabecerasPublicas(ENV)['Accept-Profile'], 'placetaedu');
});
test('el navegador pide el esquema propio', async () => {
  let h; const c = createClient({ url: 'https://abc.supabase.co', anonKey: 'sb_publishable_x', schema: 'placetaedu', fetchImpl: async (u, i) => { h = i.headers; return new Response('[]'); } });
  await c.rpc('verify_certificate', { code: 'x' }); assert.equal(h['Content-Profile'], 'placetaedu'); assert.equal(h['Accept-Profile'], 'placetaedu');
});
