// Envia la cola de correo. Dos entradas:
//  - Vercel Cron o GitHub Actions: GET o POST con "Authorization: Bearer $CRON_SECRET".
//  - El campus, con sesion abierta: POST desde el propio sitio. Solo administracion recibe el resultado.
// La cola reserva cada correo una sola vez y respeta el tope diario en la base de datos.
import { timingSafeEqual } from 'node:crypto';
import { ejecuta } from '../_lib/email/procesa.mjs';
import { leeCookie, rpc, sha256, sitio } from '../_lib/auth/comun.mjs';

const json = (b, status = 200) => new Response(JSON.stringify(b), { status, headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' } });
async function desdeCampus(request, env, deps) {
  const site = sitio(env), token = leeCookie(request, site, 'pe_sesion');
  if (!site || request.headers.get('origin') !== site || !/^[A-Za-z0-9_-]{43}$/.test(token)) return json({ error: 'unauthorized' }, 401);
  const hash = sha256(token), fetchImpl = deps.fetchImpl || globalThis.fetch;
  let admin = false;
  try {
    const [persona] = (await rpc(env, 'auth_session', { hash }, fetchImpl)) || [];
    if (!persona) return json({ error: 'unauthorized' }, 401);
    admin = await rpc(env, 'postbeca_admin', { hash }, fetchImpl).then(() => true, () => false);   // exige segundo factor
    // Con la sesion de un alumno el lote es pequeno: la peticion es corta y lo demas sigue en cola.
    const r = await ejecuta({ ...deps, env: admin ? env : { ...env, EMAIL_BATCH: '10', EMAIL_BUDGET_MS: '20000' } });
    return json(admin ? { ok: true, ...r } : { ok: true });
  } catch (e) {
    console.error(`correo: ${String(e.message).slice(0, 200)}`);
    return json({ error: e.name === 'AuthError' ? 'configuracion' : 'fallo_interno', detalle: admin && e.name === 'AuthError' ? e.message : undefined }, e.name === 'AuthError' ? 503 : 500);
  }
}
export async function handle(request, env = process.env, deps = {}) {
  if (!['GET', 'POST'].includes(request.method)) return json({ error: 'method_not_allowed' }, 405);
  if (request.method === 'POST' && !request.headers.get('authorization') && request.headers.get('origin')) return desdeCampus(request, env, deps);
  if (!env.CRON_SECRET) return json({ error: 'not_configured' }, 500);
  const m = /^Bearer (.+)$/.exec(request.headers.get('authorization') || ''), a = Buffer.from(m ? m[1] : ''), b = Buffer.from(env.CRON_SECRET);
  if (!m || a.length !== b.length || !timingSafeEqual(a, b)) return json({ error: 'unauthorized' }, 401);
  try { return json({ ok: true, ...(await ejecuta({ env, ...deps })) }); }
  catch (e) { return json({ ok: false, error: e.name === 'AuthError' ? 'configuracion' : 'fallo_interno', detalle: e.name === 'AuthError' ? e.message : undefined }, 500); }
}
export const GET = (r) => handle(r);
export const POST = (r) => handle(r);
export const maxDuration = 60;
