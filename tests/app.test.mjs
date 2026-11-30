import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { handle as google } from '../api/auth/google.mjs';
import { handle as callback } from '../api/auth/callback.mjs';

const SITE = 'https://edu.example.org';
const ENV = { PUBLIC_SITE_URL: SITE, GOOGLE_CLIENT_ID: 'cid', GOOGLE_CLIENT_SECRET: 'sec', PUBLIC_SUPABASE_URL: 'https://abc.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'srv', SUPABASE_JWT_SECRET: 'x'.repeat(40) };
const VERIFICADOR = 'v'.repeat(64), RETO = createHash('sha256').update(VERIFICADOR).digest('base64url');
const APP = { 'user-agent': 'Mozilla/5.0 PlacetaEDUApp/1.0.0', 'sec-fetch-site': 'none' };
const json = (b) => new Response(JSON.stringify(b));

async function codigo() {
  const i = await google(new Request(`${SITE}/api/auth/google?app=${RETO}&curso=redes-basicas`), ENV);
  const u = new URL(i.headers.get('location')), c = i.headers.getSetCookie()[0].split(';')[0];
  const idt = `a.${Buffer.from(JSON.stringify({ iss: 'accounts.google.com', aud: 'cid', nonce: u.searchParams.get('nonce'), exp: Date.now() / 1000 + 60, sub: 'g', email: 'a@example.org', email_verified: true })).toString('base64url')}.b`;
  const r = await callback(new Request(`${SITE}/api/auth/callback?code=c&state=${u.searchParams.get('state')}`, { headers: { cookie: c } }), ENV, async (url) => json(String(url).includes('oauth2') ? { id_token: idt } : 'uid'));
  return { r, codigo: /org\.laplaceta\.edu:\/\/auth\?code=([\w-]+)/.exec(await r.text())?.[1] };
}
const canjea = (c, v = VERIFICADOR, headers = APP, ahora = Date.now) => callback(new Request(`${SITE}/api/auth/callback?canje=${c}&verificador=${v}`, { headers }), ENV, null, ahora);
const sesion = (r) => r.headers.getSetCookie().some((x) => /pe_sesion=[\w-]{43}/.test(x));

test('app: el navegador no recibe la sesion y la app la canjea con su verificador', async () => {
  const { r, codigo: c } = await codigo();
  assert.equal(r.status, 200); assert.ok(c); assert.equal(sesion(r), false);
  const e = await canjea(c);
  assert.equal(e.headers.get('location'), `${SITE}/campus.html?curso=redes-basicas`); assert.ok(sesion(e));
});
test('app: sin el verificador, caducado, alterado o desde otra web no hay sesion', async () => {
  const { codigo: c } = await codigo();
  const alterado = (c[0] === 'A' ? 'B' : 'A') + c.slice(1);
  for (const r of [await canjea(c, 'x'.repeat(64)), await canjea(c, VERIFICADOR, APP, () => Date.now() + 121_000), await canjea(alterado),
    await canjea(c, VERIFICADOR, { ...APP, 'sec-fetch-site': 'cross-site' }), await canjea(c, VERIFICADOR, { 'user-agent': 'Mozilla/5.0' })]) assert.equal(sesion(r), false);
});
test('app: version publicada, huella del APK y enlaces verificados coherentes', () => {
  const v = JSON.parse(readFileSync('src/app/version.json'));
  assert.equal(v.sha256, createHash('sha256').update(readFileSync('src/app/PlacetaEDU.apk')).digest('hex'));
  assert.match(readFileSync('android/version.properties', 'utf8'), new RegExp(`^VERSION_CODE=${v.versionCode}$`, 'm'));
  assert.equal(JSON.parse(readFileSync('src/.well-known/assetlinks.json'))[0].target.package_name, 'org.laplaceta.org');
});
