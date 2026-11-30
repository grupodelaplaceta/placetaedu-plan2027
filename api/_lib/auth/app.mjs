// Paso de la sesion del navegador a la app Android (Google no admite el acceso dentro de una app).
// El codigo va cifrado, caduca a los 2 minutos y solo sirve con el verificador que genero la app (como PKCE).
import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'node:crypto';

export const RETO = /^[A-Za-z0-9_-]{43}$/;
const VIDA = 120_000;
const clave = (env) => createHash('sha256').update(`placetaedu-app:${env.GOOGLE_CLIENT_SECRET}`).digest();

export function sella({ token, reto, curso }, env, ahora = Date.now()) {
  const iv = randomBytes(12), c = createCipheriv('aes-256-gcm', clave(env), iv);
  const b = Buffer.concat([c.update(JSON.stringify({ token, reto, curso, caduca: ahora + VIDA })), c.final()]);
  return Buffer.concat([iv, b, c.getAuthTag()]).toString('base64url');
}
export function abre(codigo, verificador, env, ahora = Date.now()) {
  try {
    const b = Buffer.from(String(codigo), 'base64url'), d = createDecipheriv('aes-256-gcm', clave(env), b.subarray(0, 12));
    d.setAuthTag(b.subarray(-16));
    const v = JSON.parse(Buffer.concat([d.update(b.subarray(12, -16)), d.final()]).toString('utf8'));
    const reto = createHash('sha256').update(String(verificador)).digest('base64url');
    return v.caduca > ahora && v.reto === reto ? v : null;
  } catch { return null; }
}
export function paginaVuelta(codigo, cookies = []) {
  const h = new Headers({ 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
  for (const c of cookies) h.append('Set-Cookie', c);
  return new Response(`<!DOCTYPE html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex"><title>Volver a PlacetaEDU</title><link rel="stylesheet" href="/css/app.css"></head><body><main class="doc vuelta-app"><img src="/img/logo.png" alt="PlacetaEDU" width="360" height="108"><h1>Acceso completado</h1><p><a class="btn main" href="org.laplaceta.edu://auth?code=${codigo}">Volver a la app</a></p><p class="mut">El botón caduca en 2 minutos.</p></main></body></html>`, { status: 200, headers: h });
}
