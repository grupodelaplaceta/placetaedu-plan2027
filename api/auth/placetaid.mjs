// GET /api/auth/placetaid[?modo=vincular]: envia a la pasarela de PlacetaID (con state ligado a este navegador).
import { azar, cookie, json, redirige, sitio } from '../_lib/auth/comun.mjs';
import { hayPlacetaId, sesionDe, urlAcceso } from '../_lib/placeta/comun.mjs';

export async function handle(request, env = process.env) {
  if (request.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
  const site = sitio(env);
  if (!hayPlacetaId(env)) return site ? redirige(`${site}/campus.html?placetaid=no_configurado`) : json({ error: 'not_configured' }, 503);
  const modo = new URL(request.url).searchParams.get('modo') === 'vincular' ? 'vincular' : 'entrar';
  if (modo === 'vincular' && !sesionDe(request, env)) return redirige(`${site}/campus.html?placetaid=sin_sesion`);
  const estado = azar();
  const url = `${urlAcceso(env)}/?` + new URLSearchParams({ client_id: env.PLACETAID_CLIENT_ID, redirect_uri: `${site}/api/auth/placetaid/callback`, service: 'general', state: estado });
  return redirige(url, [cookie(site, 'pe_pid', `${estado}.${modo}`, 600)]);
}
export const GET = (r) => handle(r);
