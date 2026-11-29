// Acceso de servidor a Supabase. Dos modos:
//  - proyecto propio: clave secreta (SUPABASE_SERVICE_ROLE_KEY);
//  - base compartida (PUBLIC_SUPABASE_SCHEMA): clave publicable + token firmado con el rol limitado "edu_server".
import { createHmac, createPrivateKey, sign } from 'node:crypto';

export const SEGUNDOS_TOKEN = 600;
export const esquema = (env) => (/^[a-z_][a-z0-9_]{0,62}$/.test(env.PUBLIC_SUPABASE_SCHEMA || '') ? env.PUBLIC_SUPABASE_SCHEMA : '');
export const puedeFirmar = (env) => !!(env.SUPABASE_JWT_PRIVATE_JWK || env.SUPABASE_JWT_SECRET);

// Firma con SUPABASE_JWT_PRIVATE_JWK (ES256, recomendado) o, si no, con el secreto heredado SUPABASE_JWT_SECRET (HS256, sin kid).
export function firmaJwt(datosToken, env, ahora = Date.now()) {
  const iat = Math.floor(ahora / 1000), b = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const cuerpo = b({ ...datosToken, aud: 'authenticated', iat, exp: iat + SEGUNDOS_TOKEN });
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

// Las claves nuevas (sb_publishable_, sb_secret_) no son JWT: van solo en "apikey".
export const cabecerasSupabase = (key, extra = {}) => ({ apikey: key, ...(String(key).startsWith('sb_') ? {} : { Authorization: `Bearer ${key}` }), ...extra });
const perfil = (s) => ({ 'Accept-Profile': s, 'Content-Profile': s });
export const cabecerasPublicas = (env, extra = {}) => cabecerasSupabase(env.PUBLIC_SUPABASE_ANON_KEY, { ...(esquema(env) ? perfil(esquema(env)) : {}), ...extra });
export const servidorConfigurado = (env) => /^https:\/\//.test(env.PUBLIC_SUPABASE_URL || '')
  && !!(esquema(env) ? env.PUBLIC_SUPABASE_ANON_KEY && puedeFirmar(env) : env.SUPABASE_SERVICE_ROLE_KEY);
export function cabecerasServidor(env, extra = {}) {
  const s = esquema(env);
  if (!s) return cabecerasSupabase(env.SUPABASE_SERVICE_ROLE_KEY, extra);
  return { apikey: env.PUBLIC_SUPABASE_ANON_KEY, Authorization: `Bearer ${firmaJwt({ role: 'edu_server' }, env)}`, ...perfil(s), ...extra };
}
