// Acceso propio: cookies, token corto para la base de datos y llamadas de servidor. Secretos solo desde el entorno.
import { cabecerasSupabase } from '../supabase.mjs';
import { createHash, createHmac, createPrivateKey, randomBytes, sign } from 'node:crypto';

export const HORAS_SESION = 168;           // 7 dias
export const SEGUNDOS_TOKEN = 600;         // el token de la base de datos dura 10 minutos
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

// Firma con SUPABASE_JWT_PRIVATE_JWK (ES256, recomendado) o, si no, con el secreto heredado SUPABASE_JWT_SECRET (HS256, sin kid).
export function firmaToken(uid, env, ahora = Date.now()) {
  const iat = Math.floor(ahora / 1000), b = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const cuerpo = b({ sub: uid, role: 'authenticated', aud: 'authenticated', iat, exp: iat + SEGUNDOS_TOKEN });
  if (env.SUPABASE_JWT_PRIVATE_JWK) {
    const jwk = JSON.parse(env.SUPABASE_JWT_PRIVATE_JWK);
    if (jwk.kty !== 'EC' || jwk.crv !== 'P-256' || !jwk.d || !jwk.kid) throw new Error('Clave de firma no valida');
    const datos = `${b({ alg: 'ES256', typ: 'JWT', kid: jwk.kid })}.${cuerpo}`;
    return `${datos}.${sign('sha256', Buffer.from(datos), { key: createPrivateKey({ key: jwk, format: 'jwk' }), dsaEncoding: 'ieee-p1363' }).toString('base64url')}`;
  }
  if (String(env.SUPABASE_JWT_SECRET || '').length < 32) throw new Error('Falta la clave de firma');
  const datos = `${b({ alg: 'HS256', typ: 'JWT' })}.${cuerpo}`;
  return `${datos}.${createHmac('sha256', env.SUPABASE_JWT_SECRET).update(datos).digest('base64url')}`;
}
export const configurado = (env) => !!(sitio(env) && env.GOOGLE_CLIENT_ID && env.GOOGLE_CLIENT_SECRET && /^https:\/\//.test(env.PUBLIC_SUPABASE_URL || '')
  && env.SUPABASE_SERVICE_ROLE_KEY && (env.SUPABASE_JWT_PRIVATE_JWK || env.SUPABASE_JWT_SECRET));
export async function rpc(env, nombre, args, fetchImpl) {
  const key = env.SUPABASE_SERVICE_ROLE_KEY;
  const r = await fetchImpl(`${env.PUBLIC_SUPABASE_URL.replace(/\/$/, '')}/rest/v1/rpc/${nombre}`, { method: 'POST', signal: AbortSignal.timeout(8000),
    headers: cabecerasSupabase(key, { 'Content-Type': 'application/json' }), body: JSON.stringify(args) });
  if (!r.ok) throw new Error(`RPC ${nombre}: ${r.status}`);
  const t = await r.text(); return t ? JSON.parse(t) : null;
}
