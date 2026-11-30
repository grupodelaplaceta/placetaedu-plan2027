// Cliente minimo sin dependencias: sesion propia (/api/auth) y acceso a PostgREST/RPC de Supabase.
// La sesion vive en una cookie HttpOnly; el token corto de la base de datos, solo en memoria.

export class ApiError extends Error {
  constructor(status, message) { super(message); this.name = 'ApiError'; this.status = status; }
}

export function createClient({ url, anonKey, schema, fetchImpl } = {}) {
  if (!/^https:\/\/[a-z0-9.-]+$/i.test(url || '') || !anonKey) throw new Error('Configuracion de Supabase no valida');
  const base = url.replace(/\/$/, ''), f = (...a) => (fetchImpl || globalThis.fetch)(...a);
  let session = null, pendiente = null;
  // Las claves nuevas "sb_publishable_..." no son un token: solo se envian como apikey.
  const cabeceras = (extra = {}) => {
    const bearer = session ? session.access_token : anonKey.startsWith('sb_') ? null : anonKey;
    return { apikey: anonKey, ...(bearer ? { Authorization: `Bearer ${bearer}` } : {}), ...(schema ? { 'Accept-Profile': schema, 'Content-Profile': schema } : {}), 'Content-Type': 'application/json', ...extra };
  };
  async function lee(r) {
    const t = await r.text(); let d = null; try { d = t ? JSON.parse(t) : null; } catch { /* cuerpo no JSON */ }
    if (!r.ok) throw new ApiError(r.status, (d && (d.msg || d.message || d.error_description || d.error)) || 'Error de servicio');
    return d;
  }
  // Pide la sesion al servidor. Devuelve null si no hay.
  function sesion() {
    pendiente ||= (async () => {
      try {
        const d = await lee(await f('/api/auth/sesion', { credentials: 'same-origin' }));
        return (session = { access_token: d.access_token, expires_at: Date.now() + d.expires_in * 1000, user: d.user, aal2: d.aal2 === true });
      } catch (e) { if (e.status === 401) return (session = null); throw e; }
      finally { pendiente = null; }
    })();
    return pendiente;
  }
  async function pide(path, init) {
    if (session && session.expires_at - Date.now() < 60000) {
      if (!(await sesion())) throw new ApiError(401, 'La sesion ha caducado');
      init.headers.Authorization = `Bearer ${session.access_token}`;
    }
    return lee(await f(base + path, init));
  }
  return {
    get session() { return session; },
    sesion,
    // Llamadas al propio servidor (cuenta y PostBecas); los errores llevan su codigo y detalle.
    async api(ruta, cuerpo) {
      const r = await f(`/api/${ruta}`, cuerpo === undefined ? { credentials: 'same-origin' } : { method: 'POST', credentials: 'same-origin', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(cuerpo) });
      const d = await r.json().catch(() => ({}));
      if (!r.ok) throw Object.assign(new Error(d.error || 'fallo'), { detalle: d.detalle });
      return d;
    },
    async mfa(accion, codigo) { return lee(await f('/api/auth/mfa', { method: 'POST', credentials: 'same-origin', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ accion, codigo }) })); },
    async cierra() { try { await lee(await f('/api/auth/sesion', { method: 'POST', credentials: 'same-origin' })); } finally { session = null; } },
    rpc(nombre, args = {}) {
      if (!/^[a-z_][a-z0-9_]{0,62}$/.test(nombre)) throw new Error('Nombre de funcion no valido');
      return pide(`/rest/v1/rpc/${nombre}`, { method: 'POST', headers: cabeceras(), body: JSON.stringify(args) });
    },
    insert(tabla, fila) {
      if (!/^[a-z_][a-z0-9_]{0,62}$/.test(tabla)) throw new Error('Nombre de tabla no valido');
      return pide(`/rest/v1/${tabla}`, { method: 'POST', headers: cabeceras({ Prefer: 'return=minimal' }), body: JSON.stringify(fila) });
    },
    update(tabla, filtro, cambios) {
      if (!/^[a-z_][a-z0-9_]{0,62}$/.test(tabla)) throw new Error('Nombre de tabla no valido');
      if (!filtro) throw new Error('Falta el filtro');
      return pide(`/rest/v1/${tabla}?${filtro}`, { method: 'PATCH', headers: cabeceras({ Prefer: 'return=minimal' }), body: JSON.stringify(cambios) });
    },
    delete(tabla, filtro) {
      if (!/^[a-z_][a-z0-9_]{0,62}$/.test(tabla)) throw new Error('Nombre de tabla no valido');
      if (!filtro) throw new Error('Falta el filtro');
      return pide(`/rest/v1/${tabla}?${filtro}`, { method: 'DELETE', headers: cabeceras({ Prefer: 'return=minimal' }) });
    },
    select(tabla, consulta = '') {
      if (!/^[a-z_][a-z0-9_]{0,62}$/.test(tabla)) throw new Error('Nombre de tabla no valido');
      return pide(`/rest/v1/${tabla}${consulta ? '?' + consulta : ''}`, { headers: cabeceras() });
    }
  };
}
