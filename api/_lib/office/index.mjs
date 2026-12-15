// Monta el servicio de cuentas temporales de Office con sus dependencias reales (Graph, Supabase, Gmail y PDF).
import { leerConfig } from './config.mjs';
import { crearGraph } from './graph.mjs';
import { crearRepo } from './repo.mjs';
import { crearCorreo } from './correo.mjs';
import { crearServicio } from './servicio.mjs';
import { dotacionOfficePdf } from '../../../scripts/pdf.mjs';

export function servicioOffice(env = process.env, { fetchImpl = globalThis.fetch } = {}) {
  const cfg = leerConfig(env);
  return { cfg, svc: crearServicio({ repo: crearRepo(env, fetchImpl), graph: crearGraph({ ...cfg.graph, fetch: fetchImpl }), pdf: dotacionOfficePdf, correo: crearCorreo(env, { fetchImpl }), config: cfg.servicio }) };
}
