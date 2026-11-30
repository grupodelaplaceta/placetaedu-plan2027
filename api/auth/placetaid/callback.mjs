// GET /api/auth/placetaid/callback: canjea el codigo de PlacetaID v27 en el servidor y vincula el DIP o abre sesion.
// Solo vale lo que responde PlacetaID al canje; cualquier otro dato de la direccion se ignora.
import { HORAS_SESION, azar, cookie, json, leeCookie, redirige, rpc, sha256, sitio } from '../../_lib/auth/comun.mjs';
import { DIP, SIN_TOKEN, guarda, hayPlacetaId, llama, sesionDe, urlAcceso } from '../../_lib/placeta/comun.mjs';

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch, ahora = Date.now) {
  if (request.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
  if (!hayPlacetaId(env)) return json({ error: 'not_configured' }, 503);
  const site = sitio(env), q = new URL(request.url).searchParams, borra = cookie(site, 'pe_pid', '', 0);
  const [estado, modo] = leeCookie(request, site, 'pe_pid').split('.');
  const vuelve = (resultado, extra = []) => redirige(`${site}/campus.html?placetaid=${resultado}${modo === 'vincular' ? '#cuenta' : ''}`, [borra, ...extra]);
  const codigo = q.get('code') || '';
  const motivo = !estado ? 'sin_cookie' : !q.get('state') ? 'sin_state' : q.get('state') !== estado ? 'otro_state'
    : !codigo ? 'sin_codigo' : !/^[\w.-]{8,512}$/.test(codigo) ? 'codigo_raro' : '';
  if (motivo) {
    // Solo los nombres de los parametros: nunca sus valores.
    const nombres = [...q.keys()].map((k) => k.replace(/[^\w-]/g, '').slice(0, 30)).slice(0, 12).join(',');
    console.error(`placetaid: retorno no valido (${motivo}); parametros: ${nombres || 'ninguno'}`);
    return vuelve(motivo);
  }
  let paso = 'comprobar';
  try {
    const r = await llama(fetchImpl, `${urlAcceso(env)}/api/public/exchange`, { method: 'POST',
      body: { client_id: env.PLACETAID_CLIENT_ID, client_secret: env.PLACETAID_CLIENT_SECRET, code: codigo, redirect_uri: `${site}/api/auth/placetaid/callback` } });
    const p = r.datos?.claims, dip = String(p?.dip || '').toUpperCase();
    if (!r.ok || r.datos?.login_correct !== true || !p) {
      const error = String(r.datos?.error || '').replace(/[^A-Z_]/g, '').slice(0, 40);
      console.error(`placetaid: canje rechazado ${r.status} ${error}`);
      return vuelve({ INVALID_CLIENT: 'clave', INVALID_OR_EXPIRED_CODE: 'caducado' }[error] || (r.status >= 500 ? 'sin_comprobar' : 'rechazado'));
    }
    if (!DIP.test(dip)) return vuelve('sin_dip');
    paso = 'guardar';
    // Comprobante de identidad (no es una sesion): lo pide el selector de cuentas de Placeta One. Sin el, queda una marca caducada.
    const recibido = String(r.datos.identity_proof || ''), hasta = Date.parse(r.datos.identity_proof_expires_at);
    const vale = /^plidp\.[\w-]+\.[\w-]+$/.test(recibido) && recibido.length <= 4000 && hasta > ahora();
    const cifrado = guarda(vale ? recibido : SIN_TOKEN, dip, 'placetaid', env), caduca = new Date(vale ? Math.min(hasta, ahora() + 864e5) : ahora()).toISOString();
    if (modo === 'vincular') {
      const hash = sesionDe(request, env);
      if (!hash) return vuelve('sin_sesion');
      const res = await rpc(env, 'auth_placetaid_link', { hash, nuevo_dip: dip, token: cifrado, caduca }, fetchImpl);
      return vuelve(['ok', 'otro_dip', 'dip_en_uso', 'sin_sesion'].includes(res) ? res : 'fallo');
    }
    const nueva = azar();
    const entra = await rpc(env, 'auth_placetaid_login', { quien: dip, token: cifrado, caduca, nuevo_hash: sha256(nueva), horas: HORAS_SESION }, fetchImpl);
    return entra === true ? vuelve('dentro', [cookie(site, 'pe_sesion', nueva, HORAS_SESION * 3600)]) : vuelve('sin_vincular');
  } catch (e) {
    console.error(`placetaid (${paso}): ${String(e.message).slice(0, 200)}`);   // los mensajes no incluyen el token
    return vuelve(paso === 'comprobar' ? 'sin_comprobar' : 'sin_guardar');
  }
}
export const GET = (r) => handle(r);
