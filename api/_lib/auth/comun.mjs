// Acceso propio: cookies, token corto para la base de datos y llamadas de servidor. Secretos solo desde el entorno.
import { SEGUNDOS_TOKEN, cabecerasServidor, esquema, firmaJwt, puedeFirmar, servidorConfigurado } from '../supabase.mjs';
export { SEGUNDOS_TOKEN };
import { createHash, randomBytes } from 'node:crypto';

export const HORAS_SESION = 168;           // 7 dias
export const azar = (n = 32) => randomBytes(n).toString('base64url');
export const sha256 = (v) => createHash('sha256').update(v).digest('hex');

// El sitio fija las redirecciones (nunca la cabecera Host). http solo en local.
export function sitio(env) {
  const v = String(env.PUBLIC_SITE_URL || '').replace(/\/$/, '');
  return /^https:\/\/[a-z0-9.-]+(:\d+)?$/i.test(v) || /^http:\/\/localhost(:\d+)?$/.test(v) ? v : null;
}
const seguro = (site) => site.startsWith('https:');
export const nombreCookie = (site, base) => (seguro(site) ? `__Host-${base}` : base);
export function cookie(site, base, valor, segundos) {
  return `${nombreCookie(site, base)}=${valor}; Path=/; HttpOnly; SameSite=Lax; Max-Age=${segundos}${seguro(site) ? '; Secure' : ''}`;
}
export function leeCookie(request, site, base) {
  const n = `${nombreCookie(site, base)}=`;
  const c = (request.headers.get('cookie') || '').split(';').map((x) => x.trim()).find((x) => x.startsWith(n));
  return c ? c.slice(n.length) : '';
}
export function redirige(url, cookies = []) {
  const h = new Headers({ Location: url, 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
  for (const c of cookies) h.append('Set-Cookie', c);
  return new Response(null, { status: 303, headers: h });
}
export function json(cuerpo, status = 200, cookies = []) {
  const h = new Headers({ 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' });
  for (const c of cookies) h.append('Set-Cookie', c);
  return new Response(JSON.stringify(cuerpo), { status, headers: h });
}

export const firmaToken = (uid, env, ahora, aal2 = false) => firmaJwt({ sub: uid, role: esquema(env) ? 'edu_user' : 'authenticated', ...(aal2 ? { aal: 'aal2' } : {}) }, env, ahora);
export const configurado = (env) => !!(sitio(env) && env.GOOGLE_CLIENT_ID && env.GOOGLE_CLIENT_SECRET && servidorConfigurado(env) && puedeFirmar(env));
export async function rpc(env, nombre, args, fetchImpl) {
  const r = await fetchImpl(`${env.PUBLIC_SUPABASE_URL.replace(/\/$/, '')}/rest/v1/rpc/${nombre}`, { method: 'POST', signal: AbortSignal.timeout(8000),
    headers: cabecerasServidor(env, { 'Content-Type': 'application/json' }), body: JSON.stringify(args) });
  if (!r.ok) {   // el codigo y el mensaje de la base no contienen secretos y permiten diagnosticar
    const d = await r.json().catch(() => ({}));
    throw new Error(`RPC ${nombre}: ${r.status} ${d.code || ''} ${String(d.message || '').slice(0, 200)}`.trim());
  }
  const t = await r.text(); return t ? JSON.parse(t) : null;
}
