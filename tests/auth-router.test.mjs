import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { despacha, rutaDe, RUTAS } from '../api/auth.mjs';

const SITE = 'https://edu.example.org';

test('router auth: resuelve la ruta por query (reescritura) o por la URL original', () => {
  assert.equal(rutaDe(new URL(`${SITE}/api/auth?ruta=placetaid/callback&code=x`)), 'placetaid/callback');
  assert.equal(rutaDe(new URL(`${SITE}/api/auth/sesion`)), 'sesion');
  assert.equal(rutaDe(new URL(`${SITE}/api/auth/placetaid/callback?state=s`)), 'placetaid/callback');
  for (const r of ['callback', 'google', 'mfa', 'placetaid', 'sesion', 'placetaid/callback']) assert.ok(RUTAS[r]);
});

test('router auth: 404 en rutas desconocidas y 405 en metodos no admitidos', async () => {
  assert.equal((await despacha(new Request(`${SITE}/api/auth?ruta=__proto__`))).status, 404);
  assert.equal((await despacha(new Request(`${SITE}/api/auth/nada`))).status, 404);
  const r = await despacha(new Request(`${SITE}/api/auth/google`, { method: 'POST', body: '{}' }));
  assert.equal(r.status, 405);
  assert.equal(r.headers.get('allow'), 'GET');
});

test('router auth: delega con la URL original y sin el parametro ruta', async () => {
  // sin configuracion, google responde 503: llega al manejador real
  const r = await despacha(new Request(`${SITE}/api/auth?ruta=google`));
  assert.equal(r.status, 503);
});

test('el despliegue cabe en el plan Hobby de Vercel (12 funciones maximo)', () => {
  const cuenta = (d) => readdirSync(d).reduce((n, f) => {
    const p = join(d, f);
    if (statSync(p).isDirectory()) return f.startsWith('_') ? n : n + cuenta(p);
    return n + (/\.(mjs|js|ts)$/.test(f) && !f.startsWith('_') ? 1 : 0);
  }, 0);
  const n = cuenta('api');
  assert.ok(n <= 12, `hay ${n} funciones en api/`);
  const v = JSON.parse(readFileSync('vercel.json', 'utf8'));
  for (const f of Object.keys(v.functions || {})) assert.ok(statSync(f).isFile(), `vercel.json apunta a ${f}, que no existe`);
});
