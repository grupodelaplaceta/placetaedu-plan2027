// Cuentas temporales de Office (docs/OFFICE-TEMP.md): da las altas de las matriculas nuevas, reintenta las fallidas
// y borra las de cursos cerrados, certificados emitidos o matriculas terminadas. Vercel Cron o GitHub Actions
// con "Authorization: Bearer $CRON_SECRET". Sin la configuracion de Microsoft responde 503 y no hace nada.
import { timingSafeEqual } from 'node:crypto';
import { json, sha256 } from '../_lib/auth/comun.mjs';
import { officeConfigurado } from '../_lib/office/config.mjs';
import { servicioOffice } from '../_lib/office/index.mjs';

export async function handle(request, env = process.env, deps = {}) {
  if (!['GET', 'POST'].includes(request.method)) return json({ error: 'method_not_allowed' }, 405);
  const secreto = env.CRON_SECRET || '', dado = request.headers.get('authorization') || '';
  if (secreto.length < 16 || !timingSafeEqual(Buffer.from(sha256(dado)), Buffer.from(sha256(`Bearer ${secreto}`)))) return json({ error: 'forbidden' }, 401);
  if (!officeConfigurado(env)) return json({ error: 'not_configured' }, 503);
  try {
    const r = await (deps.servicio || servicioOffice(env, deps).svc).barrido();
    // Solo recuentos y codigos: ni correos, ni nombres, ni contrasenas en los registros.
    const resumen = { borradas: r.borradas, altas: r.altas, errores: r.errores.length };
    console.log(`office-temp: ${JSON.stringify(resumen)}`);
    if (r.errores.length) console.error(`office-temp errores: ${r.errores.map((e) => `${e.dotacion || '-'} ${String(e.error || e.resultado).slice(0, 120)}`).join(' | ')}`);
    return json(resumen, r.errores.length ? 207 : 200);
  } catch (e) {
    console.error(`office-temp: ${String(e.message).slice(0, 200)}`);
    return json({ error: 'fallo_interno' }, 500);
  }
}
export const GET = (r) => handle(r);
export const POST = (r) => handle(r);
export const maxDuration = 60;
