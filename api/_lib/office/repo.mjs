// Datos de las dotaciones en Supabase. Solo llama a las funciones office_temp_* (0033): con la base compartida,
// el rol edu_server no lee ni escribe tablas. Cabeceras y esquema: api/_lib/supabase.mjs.
import { cabecerasServidor } from '../supabase.mjs';

export function crearRepo(env, fetchImpl = globalThis.fetch) {
  const base = String(env.PUBLIC_SUPABASE_URL || '').replace(/\/$/, '');
  async function rpc(nombre, args = {}) {
    const r = await fetchImpl(`${base}/rest/v1/rpc/${nombre}`, { method: 'POST', signal: AbortSignal.timeout(15000), headers: cabecerasServidor(env, { 'Content-Type': 'application/json' }), body: JSON.stringify(args) });
    const t = await r.text();
    if (!r.ok) {
      let code = ''; try { code = JSON.parse(t).code || ''; } catch { /* cuerpo no JSON */ }
      throw Object.assign(new Error(`RPC ${nombre}: ${r.status}${code ? ' ' + code : ''}`), { status: r.status, conflicto: r.status === 409 || code === '23505' });
    }
    return t ? JSON.parse(t) : null;
  }
  const uno = (x) => (Array.isArray(x) ? x[0] || null : x && typeof x === 'object' && x.id === null ? null : x);
  return {
    async matricula(eid) {
      const m = uno(await rpc('office_temp_matricula', { eid }));
      return m && { id: m.id, usuario_id: m.usuario_id, curso_id: m.curso_id, estado: m.estado, curso: { titulo: m.titulo, requiere_office_temp: m.requiere_office_temp, ends_at: m.ends_at } };
    },
    alumno: async (uid) => uno(await rpc('office_temp_alumno', { uid })),
    vigente: async (uid) => uno(await rpc('office_temp_vigente', { uid })),
    upnUsado: async (upn) => (await rpc('office_temp_upn_usado', { upn })) === true,
    crear: async (f) => uno(await rpc('office_temp_crea', { uid: f.usuario_id, cid: f.curso_id, eid: f.enrollment_id, mail: f.email_personal, upn: f.upn_microsoft })),
    actualizar: async (did, cambios) => uno(await rpc('office_temp_actualiza', { did, cambios })),
    paraBaja: async () => ((await rpc('office_temp_para_baja')) || []).map((x) => ({ dotacion: x.dotacion, motivo: x.motivo })),
    altasPendientes: async () => (await rpc('office_temp_altas_pendientes')) || [],
    altasNuevas: async () => ((await rpc('office_temp_altas_nuevas')) || []).map((x) => (typeof x === 'string' ? x : x.office_temp_altas_nuevas))
  };
}
