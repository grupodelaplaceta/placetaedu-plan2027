// PlacetaID y Placeta One: direcciones, configuracion y datos cifrados. Claves solo desde el entorno, nunca al navegador.
import { configurado, leeCookie, sitio, sha256 } from '../auth/comun.mjs';
import { cifra, descifra, mfaConfigurado } from '../auth/totp.mjs';

const origen = (v, def) => { const u = String(v || def).replace(/\/$/, ''); return /^https:\/\/[a-z0-9.-]+$/i.test(u) ? u : null; };
export const urlOne = (env) => origen(env.PLACETAONE_URL, 'https://one.laplaceta.org');
// PlacetaID v27: pasarela de acceso y canje del codigo (mismo origen).
export const urlAcceso = (env) => origen(env.PLACETAID_LOGIN_URL, 'https://placetaid-web-plan2027.vercel.app');
export const hayPlacetaId = (env) => !!(configurado(env) && mfaConfigurado(env) && env.PLACETAID_CLIENT_ID && env.PLACETAID_CLIENT_SECRET && urlAcceso(env));
// Marca de un vinculo hecho con v27, que no entrega token a la aplicacion.
export const SIN_TOKEN = 'v27';
export const claveSelector = (env) => env.PLACETAONE_API_KEY || '';
export const clavePostbecas = (env) => env.POSTBECAS_API_KEY || env.PLACETAONE_API_KEY || '';
// Persona que firma ante Placeta One todas las asignaciones y pagos (dip_actor).
export const responsable = (env) => (DIP.test(env.RESPONSABLE_DIP || '') ? env.RESPONSABLE_DIP : '');
export const DIP = /^[0-9]{8}[A-Z]$/;
export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
// Cifrado en reposo ligado a la cuenta y al uso (usa MFA_SECRET_KEY).
export const guarda = (texto, uid, uso, env) => cifra(Buffer.from(texto), `${uid}:${uso}`, env);
export const abre = (cifrado, uid, uso, env) => descifra(cifrado, `${uid}:${uso}`, env).toString('utf8');
export function sesionDe(request, env) {
  const token = leeCookie(request, sitio(env), 'pe_sesion');
  return /^[A-Za-z0-9_-]{43}$/.test(token) ? sha256(token) : null;
}
export async function llama(fetchImpl, url, { method = 'GET', headers = {}, body } = {}) {
  const r = await fetchImpl(url, { method, redirect: 'error', signal: AbortSignal.timeout(10000), headers: { ...headers, ...(body ? { 'Content-Type': 'application/json' } : {}) }, body: body ? JSON.stringify(body) : undefined });
  const datos = await r.json().catch(() => null);
  return { ok: r.ok, status: r.status, datos };
}
