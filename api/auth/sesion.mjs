// GET /api/auth/sesion: devuelve la persona y un token corto. POST: cierra la sesion (solo desde el propio sitio).
import { SEGUNDOS_TOKEN, azar, configurado, cookie, firmaToken, json, leeCookie, rpc, sha256, sitio } from '../_lib/auth/comun.mjs';

// Acceso para la revision de Google Play (pulsacion larga en la app): cuenta de prueba de estudiante, sin contrasena.
// Solo existe mientras REVISION_HASTA (AAAA-MM-DD) no haya pasado. Quien conozca el gesto puede entrar en esa cuenta:
// no debe tener nunca otros roles ni datos reales.
const HORAS_REVISION = 2;
export function revisionAbierta(env, ahora = Date.now()) {
  const hasta = String(env.REVISION_HASTA || '');
  return /^\d{4}-\d{2}-\d{2}$/.test(hasta) && Date.parse(`${hasta}T23:59:59Z`) >= ahora;
}
async function revision(request, env, site, fetchImpl, ahora) {
  if (!revisionAbierta(env, ahora) || !/PlacetaEDUApp\//.test(request.headers.get('user-agent') || '')) return json({ error: 'not_found' }, 404);
  const nueva = azar();
  await rpc(env, 'auth_google_login', { sub: 'revision-google-play', mail: 'revision-play@placetaedu.invalid', nombre: 'Revisión Google Play', hash: sha256(nueva), horas: HORAS_REVISION }, fetchImpl);
  console.log('acceso de revision utilizado');
  return json({ ok: true }, 200, [cookie(site, 'pe_sesion', nueva, HORAS_REVISION * 3600)]);
}

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch, ahora = Date.now()) {
  if (!['GET', 'POST'].includes(request.method)) return json({ error: 'method_not_allowed' }, 405);
  if (!configurado(env)) return json({ error: 'not_configured' }, 503);
  const site = sitio(env), token = leeCookie(request, site, 'pe_sesion'), borra = cookie(site, 'pe_sesion', '', 0);
  const valido = /^[A-Za-z0-9_-]{43}$/.test(token);
  if (request.method === 'POST' && request.headers.get('origin') !== site) return json({ error: 'forbidden' }, 403);
  try {
    if (request.method === 'POST' && new URL(request.url).searchParams.has('revision')) return await revision(request, env, site, fetchImpl, ahora);
    if (request.method === 'POST') { if (valido) await rpc(env, 'auth_logout', { hash: sha256(token) }, fetchImpl); return json({ ok: true }, 200, [borra]); }
    const [fila] = valido ? (await rpc(env, 'auth_session', { hash: sha256(token) }, fetchImpl)) || [] : [];
    if (!fila) return json({ error: 'sin_sesion' }, 401, token ? [borra] : []);
    // Si falla (p. ej. sin la actualizacion 0012) se entra sin segundo factor: nunca con mas permisos.
    const aal2 = (await rpc(env, 'auth_session_aal', { hash: sha256(token) }, fetchImpl).catch(() => false)) === true;
    return json({ user: { id: fila.user_id, email: fila.email, name: fila.name }, aal2, access_token: firmaToken(fila.user_id, env, undefined, aal2), expires_in: SEGUNDOS_TOKEN });
  } catch { return json({ error: 'fallo_interno' }, 500); }
}
export const GET = (r) => handle(r);
export const POST = (r) => handle(r);
