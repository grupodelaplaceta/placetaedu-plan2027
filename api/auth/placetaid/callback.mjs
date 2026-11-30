// GET /api/auth/placetaid/callback: comprueba el token ante PlacetaID y vincula el DIP o abre sesion.
// El parametro «user» de la direccion se ignora: solo vale lo que responde PlacetaID al token.
import { HORAS_SESION, azar, cookie, json, leeCookie, redirige, rpc, sha256, sitio } from '../../_lib/auth/comun.mjs';
import { DIP, guarda, hayPlacetaId, llama, sesionDe, urlPlacetaId } from '../../_lib/placeta/comun.mjs';

const caducidad = (token, ahora) => {
  const exp = Number(JSON.parse(Buffer.from(token.split('.')[1] || '', 'base64url').toString('utf8') || '{}').exp) * 1000;
  return new Date(exp > ahora ? Math.min(exp, ahora + 5 * 864e5) : ahora + 36e5).toISOString();
};
export async function handle(request, env = process.env, fetchImpl = globalThis.fetch, ahora = Date.now) {
  if (request.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
  if (!hayPlacetaId(env)) return json({ error: 'not_configured' }, 503);
  const site = sitio(env), q = new URL(request.url).searchParams, borra = cookie(site, 'pe_pid', '', 0);
  const [estado, modo] = leeCookie(request, site, 'pe_pid').split('.');
  const vuelve = (resultado, extra = []) => redirige(`${site}/campus.html?placetaid=${resultado}${modo === 'vincular' ? '#cuenta' : ''}`, [borra, ...extra]);
  const token = q.get('placetaid_token') || q.get('token') || '';
  const motivo = !estado ? 'sin_cookie' : !q.get('state') ? 'sin_state' : q.get('state') !== estado ? 'otro_state'
    : !token ? 'sin_token' : !/^[\w-]+\.[\w-]+\.[\w-]+$/.test(token) || token.length > 4000 ? 'token_raro' : '';
  if (motivo) {
    // Solo los nombres de los parametros: nunca sus valores.
    const nombres = [...q.keys()].map((k) => k.replace(/[^\w-]/g, '').slice(0, 30)).slice(0, 12).join(',');
    console.error(`placetaid: retorno no valido (${motivo}); parametros: ${nombres || 'ninguno'}`);
    return vuelve(motivo);
  }
  let paso = 'comprobar';
  try {
    const r = await llama(fetchImpl, `${urlPlacetaId(env)}/api/auth/session`, { headers: { Authorization: `Bearer ${token}` } });
    const p = r.datos?.registro, dip = String(p?.dip || '').toUpperCase();
    if (!r.ok || !p || p.banned || p.accesoComo === 'empresa') return vuelve('rechazado');
    if (!DIP.test(dip)) return vuelve('sin_dip');
    paso = 'guardar';
    const caduca = caducidad(token, ahora());
    // Se cifra ligado al DIP: sirve igual al vincular y al entrar.
    const cifrado = guarda(token, dip, 'placetaid', env);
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
