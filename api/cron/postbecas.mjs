// Repaso diario de las PostBecas: programa lo aprobado, paga cursos acabados y da de baja los abandonados.
// Solo actua con los pagos activados por administracion. Llamada por el cron con Authorization: Bearer CRON_SECRET.
import { timingSafeEqual } from 'node:crypto';
import { configurado, json, rpc, sha256 } from '../_lib/auth/comun.mjs';
import { mfaConfigurado } from '../_lib/auth/totp.mjs';
import { clavePostbecas, responsable, urlOne } from '../_lib/placeta/comun.mjs';
import { sincroniza } from '../postbecas.mjs';

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch, ahora = Date.now) {
  if (request.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
  const secreto = env.CRON_SECRET || '', dado = request.headers.get('authorization') || '';
  if (secreto.length < 16 || !timingSafeEqual(Buffer.from(sha256(dado)), Buffer.from(sha256(`Bearer ${secreto}`)))) return json({ error: 'forbidden' }, 401);
  if (!configurado(env) || !mfaConfigurado(env) || !clavePostbecas(env) || !urlOne(env) || !responsable(env)) return json({ error: 'not_configured' }, 503);
  try {
    const { cuenta } = await sincroniza(env, fetchImpl, (await rpc(env, 'postbeca_sync_cron', {}, fetchImpl)) || [], ahora);
    console.log(`postbecas diario: ${JSON.stringify(cuenta)}`);
    return json(cuenta);
  } catch (e) {
    console.error(`postbecas diario: ${String(e.message).slice(0, 200)}`);
    return json({ error: 'fallo_interno' }, 500);
  }
}
export const GET = (r) => handle(r);
