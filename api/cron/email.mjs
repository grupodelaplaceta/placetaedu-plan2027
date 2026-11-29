// Vercel Cron / GitHub Actions: GET o POST /api/cron/email con "Authorization: Bearer $CRON_SECRET".
import { timingSafeEqual } from 'node:crypto';
import { ejecuta } from '../_lib/email/procesa.mjs';

const json = (b, status = 200) => new Response(JSON.stringify(b), { status, headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' } });
export async function handle(request, env = process.env, deps = {}) {
  if (!['GET', 'POST'].includes(request.method)) return json({ error: 'method_not_allowed' }, 405);
  if (!env.CRON_SECRET) return json({ error: 'not_configured' }, 500);
  const m = /^Bearer (.+)$/.exec(request.headers.get('authorization') || ''), a = Buffer.from(m ? m[1] : ''), b = Buffer.from(env.CRON_SECRET);
  if (!m || a.length !== b.length || !timingSafeEqual(a, b)) return json({ error: 'unauthorized' }, 401);
  try { return json({ ok: true, ...(await ejecuta({ env, ...deps })) }); }
  catch (e) { return json({ ok: false, error: e.name === 'AuthError' ? 'configuracion' : 'fallo_interno', detalle: e.name === 'AuthError' ? e.message : undefined }, 500); }
}
export const GET = (r) => handle(r);
export const POST = (r) => handle(r);
export const maxDuration = 60;
