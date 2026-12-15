// Operacion manual de las cuentas temporales de Office. Con las variables del servidor en .env.local (nunca en el repositorio):
//   node --env-file=.env.local scripts/office-temp.mjs licencias                     -> licencias libres y planes que se desactivan
//   node --env-file=.env.local scripts/office-temp.mjs barrido                       -> lo mismo que el cron
//   node --env-file=.env.local scripts/office-temp.mjs alta <enrollment_id>
//   node --env-file=.env.local scripts/office-temp.mjs baja <usuario_id> <curso_id> <motivo>
import { servicioOffice } from '../api/_lib/office/index.mjs';

const { cfg, svc } = servicioOffice();
const [orden, ...args] = process.argv.slice(2);
const acciones = {
  barrido: () => svc.barrido(),
  licencias: async () => { const l = await svc.licencia(); return { sku: cfg.servicio.sku, libres: l.libres, planesDeshabilitados: cfg.servicio.planesDeshabilitados }; },
  alta: () => svc.alta(args[0]),
  baja: () => svc.baja({ usuarioId: args[0], cursoId: args[1], motivo: args[2] })
};
if (!acciones[orden]) { console.error('Uso: office-temp.mjs licencias | barrido | alta <enrollment_id> | baja <usuario_id> <curso_id> <motivo>'); process.exit(2); }
const r = await acciones[orden]();
console.log(JSON.stringify(r, null, 2));
process.exit(r?.resultado === 'error' || r?.errores?.length ? 1 : 0);
