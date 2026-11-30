// GET /api/auth/google: inicia el acceso con Google (codigo de autorizacion + PKCE + state + nonce).
import { createHash } from 'node:crypto';
import { azar, configurado, cookie, json, redirige, sitio } from '../_lib/auth/comun.mjs';

import { RETO } from '../_lib/auth/app.mjs';

export async function handle(request, env = process.env) {
  if (request.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
  if (!configurado(env)) return json({ error: 'not_configured' }, 503);
  const site = sitio(env), estado = azar(), nonce = azar(), verificador = azar(48);
  const pedido = new URL(request.url).searchParams.get('curso') || '', curso = /^[a-z0-9-]{3,80}$/.test(pedido) ? pedido : '';
  const reto = new URL(request.url).searchParams.get('app') || '', app = RETO.test(reto) ? reto : '';   // acceso desde la app Android
  const url = 'https://accounts.google.com/o/oauth2/v2/auth?' + new URLSearchParams({ client_id: env.GOOGLE_CLIENT_ID, redirect_uri: `${site}/api/auth/callback`,
    response_type: 'code', scope: 'openid email profile', state: estado, nonce, prompt: 'select_account',
    code_challenge: createHash('sha256').update(verificador).digest('base64url'), code_challenge_method: 'S256' });
  return redirige(url, [cookie(site, 'pe_oauth', `${estado}.${nonce}.${verificador}.${curso}.${app}`, 600)]);
}
export const GET = (r) => handle(r);
