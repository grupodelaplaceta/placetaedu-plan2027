import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { base32, codigo, comprueba, cifra, descifra } from '../api/_lib/auth/totp.mjs';
import { handle as mfa } from '../api/_lib/rutas/auth/mfa.mjs';
import { handle as sesion } from '../api/_lib/rutas/auth/sesion.mjs';
import { actualizacion, completa } from '../scripts/gen-compartida.mjs';

const SITE = 'https://edu.example.org', UID = '123e4567-e89b-12d3-a456-426614174000';
const ENV = { PUBLIC_SITE_URL: SITE, GOOGLE_CLIENT_ID: 'c', GOOGLE_CLIENT_SECRET: 's', PUBLIC_SUPABASE_URL: 'https://abc.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'srv', SUPABASE_JWT_SECRET: 'x'.repeat(40), MFA_SECRET_KEY: 'm'.repeat(40) };
const S = Buffer.from('12345678901234567890'), COOKIE = `__Host-pe_sesion=${'a'.repeat(43)}`;
const pet = (body, h = {}) => new Request(`${SITE}/api/auth/mfa`, { method: 'POST', headers: { cookie: COOKIE, origin: SITE, ...h }, body: JSON.stringify(body) });
function base(extra = {}) {
  const llamadas = [];
  return { llamadas, f: async (u, i) => { const n = String(u).split('/rpc/')[1]; llamadas.push([n, JSON.parse(i.body)]);
    return new Response(JSON.stringify({ auth_session: [{ user_id: UID, email: 'a@example.org', name: 'A' }], auth_mfa_start: true, auth_mfa_success: true, auth_session_aal: true, ...extra }[n] ?? null)); } };
}
test('TOTP: vectores de la RFC 6238 y ventana sin reutilizacion', () => {
  assert.equal(codigo(S, 1), '287082'); assert.equal(codigo(S, Math.floor(1111111109 / 30)), '081804'); assert.equal(base32(S), 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
  assert.equal(comprueba(S, '287082', 0, 59000), 1); assert.equal(comprueba(S, '287082', 1, 59000), null); assert.equal(comprueba(S, '287082', 0, 200000), null); assert.equal(comprueba(S, '28708', 0, 59000), null);
});
test('la clave se cifra ligada a la cuenta', () => {
  const c = cifra(S, UID, ENV); assert.deepEqual(descifra(c, UID, ENV), S);
  assert.throws(() => descifra(c, 'otra', ENV)); assert.throws(() => descifra(c, UID, { MFA_SECRET_KEY: 'z'.repeat(40) }));
});
test('mfa: exige origen, sesion y configuracion', async () => {
  const b = base();
  assert.equal((await mfa(pet({ accion: 'iniciar' }, { origin: 'https://malo.example' }), ENV, b.f)).status, 403);
  assert.equal((await mfa(pet({ accion: 'iniciar' }, { cookie: '' }), ENV, b.f)).status, 401);
  assert.equal((await mfa(pet({ accion: 'iniciar' }), { ...ENV, MFA_SECRET_KEY: 'corta' }, b.f)).status, 503);
  assert.equal(b.llamadas.length, 0);
});
test('mfa: la clave se envia cifrada a la base y un codigo valido eleva', async () => {
  const b = base(), d = await (await mfa(pet({ accion: 'iniciar' }), ENV, b.f)).json();
  assert.match(d.clave, /^[A-Z2-7]{32}$/); assert.ok(!JSON.stringify(b.llamadas).includes(d.clave));
  const v = base({ auth_mfa_attempt: [{ secret_enc: cifra(S, UID, ENV), last_step: 0, locked: false }] });
  assert.equal((await mfa(pet({ accion: 'verificar', codigo: '287082' }), ENV, v.f, () => 59000)).status, 200);
  assert.deepEqual(v.llamadas.at(-1), ['auth_mfa_success', { hash: v.llamadas[0][1].hash, step: 1 }]);
  const mal = base({ auth_mfa_attempt: [{ secret_enc: cifra(S, UID, ENV), last_step: 0, locked: false }] });
  assert.equal((await mfa(pet({ accion: 'verificar', codigo: '000000' }), ENV, mal.f, () => 59000)).status, 400); assert.ok(!mal.llamadas.some(([n]) => n === 'auth_mfa_success'));
  assert.equal((await mfa(pet({ accion: 'verificar', codigo: '287082' }), ENV, base({ auth_mfa_attempt: [{ locked: true }] }).f)).status, 429);
});
test('el token solo lleva aal2 si la base lo confirma; sin la actualizacion se entra sin el', async () => {
  const req = () => new Request(`${SITE}/api/auth/sesion`, { headers: { cookie: COOKIE } });
  const aal = async (f) => JSON.parse(Buffer.from((await (await sesion(req(), ENV, f)).json()).access_token.split('.')[1], 'base64url')).aal;
  assert.equal(await aal(base().f), 'aal2'); assert.equal(await aal(base({ auth_session_aal: false }).f), undefined);
  const sin = base(); assert.equal(await aal(async (u, i) => (String(u).endsWith('auth_session_aal') ? new Response('{}', { status: 404 }) : sin.f(u, i))), undefined);
});
test('la actualizacion compartida esta al dia', () => {
  assert.equal(readFileSync(new URL('../supabase/compartida/actualizar-todo.sql', import.meta.url), 'utf8'), completa());
  for (const n of ['0012', '0013', '0014', '0015', '0016', '0017', '0018', '0019', '0020', '0021', '0022', '0023', '0024', '0025', '0026']) assert.equal(readFileSync(new URL(`../supabase/compartida/actualizar-${n}.sql`, import.meta.url), 'utf8'), actualizacion(n));
});
