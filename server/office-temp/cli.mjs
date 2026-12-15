// Operacion manual y trabajo programado. Uso (con las variables de entorno cargadas, solo en servidor):
//   node server/office-temp/cli.mjs barrido                       -> red de seguridad diaria
//   node server/office-temp/cli.mjs licencias                     -> licencias libres y planes que se desactivan
//   node server/office-temp/cli.mjs alta <enrollment_id>
//   node server/office-temp/cli.mjs baja <usuario_id> <curso_id> <motivo>
import { leerConfig } from './config.mjs';
import { crearGraph } from './graph.mjs';
import { crearRepoSupabase } from './repo-supabase.mjs';
import { crearServicio } from './servicio.mjs';
import { dotacionOfficePdf } from '../../scripts/pdf.mjs';

// TECH-018: PlacetaEDU aun no tiene proveedor de correo. Hasta conectarlo, las altas quedan en estado
// 'activa' con correo_enviado = false y el barrido las reintenta cuando exista.
async function correoNoConfigurado() { throw new Error('Envio de correo no configurado (TECH-018)'); }

const cfg = leerConfig();
const graph = crearGraph(cfg.graph);
const svc = crearServicio({ repo: crearRepoSupabase(cfg.supabase), graph, pdf: dotacionOfficePdf, correo: correoNoConfigurado, config: cfg.servicio });

const [orden, ...args] = process.argv.slice(2);
const acciones = {
  barrido: () => svc.barrido(),
  licencias: async () => { const l = await svc.licencia(); return { sku: cfg.servicio.sku, libres: l.libres, planesDeshabilitados: cfg.servicio.planesDeshabilitados }; },
  alta: () => svc.alta(args[0]),
  baja: () => svc.baja({ usuarioId: args[0], cursoId: args[1], motivo: args[2] })
};
if (!acciones[orden]) { console.error('Uso: cli.mjs barrido | licencias | alta <enrollment_id> | baja <usuario_id> <curso_id> <motivo>'); process.exit(2); }
const r = await acciones[orden]();
console.log(JSON.stringify(r, null, 2));
process.exit(r?.resultado === 'error' || r?.errores?.length ? 1 : 0);
