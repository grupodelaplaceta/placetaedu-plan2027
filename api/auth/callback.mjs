// GET /api/auth/callback: canjea el codigo, comprueba la identidad y abre la sesion.
import { HORAS_SESION, azar, configurado, cookie, json, leeCookie, redirige, rpc, sha256, sitio } from '../_lib/auth/comun.mjs';

// El id_token llega directamente de Google por TLS a cambio del secreto del cliente; aun asi se validan sus datos.
export function identidad(idToken, { clientId, nonce, ahora = Date.now() }) {
  const d = JSON.parse(Buffer.from(String(idToken).split('.')[1] || '', 'base64url').toString('utf8'));
  if (!['https://accounts.google.com', 'accounts.google.com'].includes(d.iss) || d.aud !== clientId || d.nonce !== nonce || !(d.exp * 1000 > ahora)) throw new Error('Identidad no valida');
  if (d.email_verified !== true || !d.email || !d.sub) throw new Error('Correo no verificado');
  return { sub: String(d.sub), email: String(d.email), nombre: String(d.name || '') };
}
export async function handle(request, env = process.env, fetchImpl = globalThis.fetch) {
  if (request.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
  if (!configurado(env)) return json({ error: 'not_configured' }, 503);
  const site = sitio(env), q = new URL(request.url).searchParams, borra = cookie(site, 'pe_oauth', '', 0);
  const [estado, nonce, verificador, curso] = leeCookie(request, site, 'pe_oauth').split('.');
  const falla = () => redirige(`${site}/campus.html?error=acceso`, [borra]);
  if (!estado || !verificador || q.get('state') !== estado || !q.get('code')) return falla();
  try {
    const r = await fetchImpl('https://oauth2.googleapis.com/token', { method: 'POST', signal: AbortSignal.timeout(8000), headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ client_id: env.GOOGLE_CLIENT_ID, client_secret: env.GOOGLE_CLIENT_SECRET, code: q.get('code'), code_verifier: verificador, redirect_uri: `${site}/api/auth/callback`, grant_type: 'authorization_code' }) });
    if (!r.ok) return falla();
    const quien = identidad((await r.json()).id_token, { clientId: env.GOOGLE_CLIENT_ID, nonce });
    const token = azar();
    await rpc(env, 'auth_google_login', { sub: quien.sub, mail: quien.email, nombre: quien.nombre, hash: sha256(token), horas: HORAS_SESION }, fetchImpl);
    return redirige(`${site}/campus.html${curso ? `?curso=${curso}` : ''}`, [borra, cookie(site, 'pe_sesion', token, HORAS_SESION * 3600)]);
  } catch { return falla(); }
}
export const GET = (r) => handle(r);
