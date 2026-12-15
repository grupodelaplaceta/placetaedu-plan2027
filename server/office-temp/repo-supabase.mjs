// Acceso a datos con la API REST de Supabase (PostgREST y Auth admin) y la clave service_role.
// Solo servidor: la clave salta RLS. Tabla y columnas en supabase/migrations/0003_office_temp.sql.
const VIGENTES = 'in.(pendiente,activa,error)';

export function crearRepoSupabase({ url, serviceRoleKey, fetch: f = globalThis.fetch }) {
  const base = url.replace(/\/$/, '');
  const h = { apikey: serviceRoleKey, authorization: `Bearer ${serviceRoleKey}` };

  async function rest(metodo, ruta, cuerpo) {
    const r = await f(`${base}/rest/v1/${ruta}`, {
      method: metodo,
      headers: { ...h, 'content-type': 'application/json', prefer: 'return=representation' },
      body: cuerpo ? JSON.stringify(cuerpo) : undefined
    });
    const j = await r.json().catch(() => null);
    if (!r.ok) {
      const e = new Error(`Supabase ${r.status}: ${j?.message || r.statusText}`);
      e.conflicto = r.status === 409 && /una_vigente/.test(j?.message || '');
      throw e;
    }
    return j;
  }
  const uno = async (p) => (await p)?.[0] || null;
  const q = encodeURIComponent;

  return {
    async matricula(id) {
      const m = await uno(rest('GET', `enrollments?id=eq.${q(id)}&select=id,user_id,course_id,status,courses(title,requiere_office_temp,ends_at)`));
      return m && { id: m.id, usuario_id: m.user_id, curso_id: m.course_id, estado: m.status, curso: { titulo: m.courses.title, requiere_office_temp: m.courses.requiere_office_temp, ends_at: m.courses.ends_at } };
    },
    async alumno(id) {
      const r = await f(`${base}/auth/v1/admin/users/${q(id)}`, { headers: h });
      if (r.status === 404) return null;
      if (!r.ok) throw new Error(`Supabase Auth ${r.status}`);
      const u = await r.json();
      const p = await uno(rest('GET', `profiles?id=eq.${q(id)}&select=display_name`));
      return { email: u.email, email_verificado: Boolean(u.email_confirmed_at), nombre: p?.display_name || '' };
    },
    vigente: (usuarioId) => uno(rest('GET', `dotaciones_office_temp?usuario_id=eq.${q(usuarioId)}&estado=${VIGENTES}&select=*`)),
    crear: (fila) => uno(rest('POST', 'dotaciones_office_temp', fila)),
    actualizar: (id, cambios) => uno(rest('PATCH', `dotaciones_office_temp?id=eq.${q(id)}`, { ...cambios, updated_at: new Date().toISOString() })),
    upnUsado: async (upn) => Boolean(await uno(rest('GET', `dotaciones_office_temp?upn_microsoft=eq.${q(upn)}&select=id`))),
    /** Dotaciones vigentes que ya deberian estar borradas: curso cerrado, certificado emitido o matricula terminada. */
    async paraBaja(ahora) {
      const filas = await rest('GET', `dotaciones_office_temp?estado=${VIGENTES}&select=*,courses(ends_at),enrollments(status,certificates(id))`);
      const out = [];
      for (const d of filas) {
        const { courses: c, enrollments: e, ...dotacion } = d;
        let motivo = null;
        const cert = e?.certificates; // uno a uno: PostgREST devuelve objeto o null
        if (Array.isArray(cert) ? cert.length : cert) motivo = 'certificado_emitido';
        else if (c?.ends_at && new Date(c.ends_at) <= ahora) motivo = 'curso_finalizado';
        else if (e && ['completed', 'cancelled'].includes(e.status)) motivo = e.status === 'completed' ? 'curso_finalizado' : 'baja_manual';
        if (motivo) out.push({ dotacion, motivo });
      }
      return out;
    },
    /** Altas a medias para reintentar: error, activa sin correo o pendiente parada mas de 15 minutos. */
    altasPendientes() {
      const parada = new Date(Date.now() - 15 * 60_000).toISOString();
      return rest('GET', `dotaciones_office_temp?or=(estado.eq.error,and(estado.eq.activa,correo_enviado.is.false),and(estado.eq.pendiente,updated_at.lt.${q(parada)}))&select=*`);
    }
  };
}
