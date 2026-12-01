// Eleccion de la cuenta bancaria con el selector de Placeta One. El IBAN va de servidor a servidor y se guarda cifrado.
//   POST /api/cuenta  crea la solicitud y devuelve la direccion de la ventana
//   GET  /api/cuenta  consulta la solicitud abierta y, si se autorizo, guarda la cuenta
import { configurado, json, rpc, sitio } from './_lib/auth/comun.mjs';
import { mfaConfigurado } from './_lib/auth/totp.mjs';
import { SIN_TOKEN, abre, claveSelector, guarda, llama, sesionDe, urlOne } from './_lib/placeta/comun.mjs';

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch) {
  if (!['GET', 'POST'].includes(request.method)) return json({ error: 'method_not_allowed' }, 405);
  if (!configurado(env) || !mfaConfigurado(env) || !claveSelector(env) || !urlOne(env)) return json({ error: 'not_configured' }, 503);
  const site = sitio(env), hash = sesionDe(request, env), base = `${urlOne(env)}/api/v1/bk/selector`;
  if (!hash) return json({ error: 'sin_sesion' }, 401);
  if (request.method === 'POST' && request.headers.get('origin') !== site) return json({ error: 'forbidden' }, 403);
  try {
    const [yo] = (await rpc(env, 'auth_account_context', { hash }, fetchImpl)) || [];
    if (!yo) return json({ error: 'sin_placetaid' }, 409);
    if (request.method === 'POST') {
      // El selector de Placeta One necesita el comprobante de identidad de PlacetaID.
      if (abre(yo.token_enc, yo.dip, 'placetaid', env) === SIN_TOKEN) return json({ error: 'selector_incompatible' }, 409);
      if (!yo.vigente) return json({ error: 'placetaid_caducado' }, 409);
      // «joven»: la cuenta de Placeta Joven, la unica que vale para sus PostBecas.
      const joven = (await request.json().catch(() => null))?.tipo === 'joven';
      const r = await llama(fetchImpl, base, { method: 'POST', headers: { 'x-api-key': claveSelector(env) },
        body: { placetaid_token: abre(yo.token_enc, yo.dip, 'placetaid', env), dip: yo.dip, origen: site, finalidad: joven ? 'Cobrar la PostBeca de Placeta Joven' : 'Cobrar la PostBeca', tipos: joven ? ['joven'] : ['personal', 'joven'] } });
      const s = r.datos;
      if (!r.ok || typeof s?.id !== 'string' || !/^[\w-]{1,100}$/.test(s.id) || ![urlOne(env), 'https://placetaone.vercel.app'].some((o) => String(s.url).startsWith(`${o}/`))) {
        console.error(`selector: ${r.status} ${String(s?.error || '').slice(0, 120)}`); return json({ error: 'selector_no_disponible' }, 502);
      }
      await rpc(env, 'auth_selector_set', { hash, solicitud: s.id, ...(joven ? { joven: true } : {}) }, fetchImpl);
      return json({ url: s.url });
    }
    if (!yo.selector_id) return json({ estado: 'sin_solicitud' });
    const r = await llama(fetchImpl, `${base}/${encodeURIComponent(yo.selector_id)}`, { headers: { 'x-api-key': claveSelector(env), 'x-dip': yo.dip } });
    if (!r.ok) return json({ error: 'selector_no_disponible' }, 502);
    const s = r.datos?.solicitud, iban = String(s?.cuenta?.iban || '').replace(/\s/g, '');
    if (s?.estado !== 'autorizada') return json({ estado: String(s?.estado || 'pendiente').slice(0, 20) });
    if (s.dip !== yo.dip || !/^[A-Z0-9-]{6,40}$/i.test(iban)) return json({ error: 'respuesta_no_valida' }, 502);
    const tipo = ['personal', 'joven'].includes(s.cuenta.tipo) ? s.cuenta.tipo : null;
    const guardada = await rpc(env, 'auth_account_save', { hash, solicitud: yo.selector_id, iban: guarda(iban, yo.user_id, 'iban', env), mascara: `••••${iban.slice(-4)}`, ...(tipo ? { tipo } : {}) }, fetchImpl);
    if (guardada === false) return json({ error: 'cuenta_no_valida' }, 409);
    return json({ estado: 'autorizada' });
  } catch (e) {
    console.error(`cuenta: ${String(e.message).slice(0, 200)}`);
    return json({ error: 'fallo_interno' }, 500);
  }
}
export const GET = (r) => handle(r);
export const POST = (r) => handle(r);
