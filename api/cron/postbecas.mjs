// Liquidacion de los viernes: asigna lo aprobado y pendiente en fondos que pagan al asignar (Placeta One paga en el acto).
// Solo actua si un administrador la ha activado; ante el banco firma RESPONSABLE_DIP. Llamada por el cron con Authorization: Bearer CRON_SECRET.
import { timingSafeEqual } from 'node:crypto';
import { configurado, json, rpc, sha256 } from '../_lib/auth/comun.mjs';
import { mfaConfigurado } from '../_lib/auth/totp.mjs';
import { clavePostbecas, responsable, urlOne } from '../_lib/placeta/comun.mjs';
import { asigna, fondos } from '../postbecas.mjs';

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch, ahora = Date.now) {
  if (request.method !== 'GET') return json({ error: 'method_not_allowed' }, 405);
  const secreto = env.CRON_SECRET || '', dado = request.headers.get('authorization') || '';
  if (secreto.length < 16 || !timingSafeEqual(Buffer.from(sha256(dado)), Buffer.from(sha256(`Bearer ${secreto}`)))) return json({ error: 'forbidden' }, 401);
  if (!configurado(env) || !mfaConfigurado(env) || !clavePostbecas(env) || !urlOne(env) || !responsable(env)) return json({ error: 'not_configured' }, 503);
  const inicio = ahora();
  if (new Date(inicio).getUTCDay() !== 5) return json({ omitido: 'solo_viernes' });
  try {
    const lista = (await rpc(env, 'postbeca_cron_list', {}, fetchImpl)) || [];
    const pagan = new Set(lista.length ? (await fondos(env, fetchImpl)).filter((f) => f.estado === 'abierto' && f.pago === 'al_asignar').map((f) => f.id) : []);
    const cuenta = { pagadas: 0, fallidas: 0, sin_autopago: 0, aplazadas: 0 };
    for (const { enrollment_id: eid, fondo } of lista) {   // de una en una: el total por persona y fondo es acumulado
      if (!pagan.has(fondo)) { cuenta.sin_autopago += 1; continue; }
      if (ahora() - inicio > 45000) { cuenta.aplazadas += 1; continue; }
      try {
        const r = await asigna(env, fetchImpl, eid, { reserva: () => rpc(env, 'postbeca_cron_assign', { eid }, fetchImpl), marca: (m) => rpc(env, 'postbeca_cron_result', m, fetchImpl) });
        cuenta[r.ok ? 'pagadas' : 'fallidas'] += 1;
      } catch (e) { cuenta.fallidas += 1; console.error(`liquidacion: ${String(e.message).slice(0, 200)}`); }
    }
    console.log(`liquidacion: ${JSON.stringify(cuenta)}`);
    return json(cuenta);
  } catch (e) {
    console.error(`liquidacion: ${String(e.message).slice(0, 200)}`);
    return json({ error: 'fallo_interno' }, 500);
  }
}
export const GET = (r) => handle(r);
