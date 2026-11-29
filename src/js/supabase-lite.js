// Cliente minimo de Supabase sin dependencias: Auth con PKCE (Google / PlacetaID) y acceso a PostgREST/RPC.
// Los tokens viven SOLO en memoria (no en localStorage). En sessionStorage solo se guarda el verificador PKCE durante la redireccion.
export const b64url = (buf) => btoa(String.fromCharCode(...new Uint8Array(buf))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
export function verificador(bytes = 48) { const u = new Uint8Array(bytes); crypto.getRandomValues(u); return b64url(u); }
export async function retoS256(v) { return b64url(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(v))); }

export class ApiError extends Error {
  constructor(status, message) { super(message); this.name = 'ApiError'; this.status = status; }
}

export function createClient({ url, anonKey, fetchImpl, storage } = {}) {
  if (!/^https:\/\/[a-z0-9.-]+$/i.test(url || '') || !anonKey) throw new Error('Configuracion de Supabase no valida');
  const base = url.replace(/\/$/, ''), f = (...a) => (fetchImpl || globalThis.fetch)(...a), kv = storage || globalThis.sessionStorage;
  let session = null;
  const cabeceras = (extra = {}) => ({ apikey: anonKey, Authorization: `Bearer ${session ? session.access_token : anonKey}`, 'Content-Type': 'application/json', ...extra });
  async function pide(path, init) {
    const r = await f(base + path, init);
    const t = await r.text(); let d = null; try { d = t ? JSON.parse(t) : null; } catch { /* cuerpo no JSON */ }
    if (!r.ok) throw new ApiError(r.status, (d && (d.msg || d.message || d.error_description || d.error)) || 'Error de servicio');
    return d;
  }
  const guarda = (d) => { session = { access_token: d.access_token, refresh_token: d.refresh_token, expires_at: Date.now() + (d.expires_in || 3600) * 1000, user: d.user || null }; return session; };
  return {
    get session() { return session; },
    async urlOAuth(provider, redirectTo) {
      if (!/^[a-z0-9_:-]{2,40}$/i.test(provider || '')) throw new Error('Proveedor no valido');
      const v = verificador(); kv.setItem('pkce_verifier', v);
      const q = new URLSearchParams({ provider, redirect_to: redirectTo, code_challenge: await retoS256(v), code_challenge_method: 's256' });
      return `${base}/auth/v1/authorize?${q}`;
    },
    async canjeaCodigo(code) {
      const v = kv.getItem('pkce_verifier'); kv.removeItem('pkce_verifier');
      if (!v) throw new Error('Falta el verificador PKCE: inicia el acceso de nuevo');
      return guarda(await pide('/auth/v1/token?grant_type=pkce', { method: 'POST', headers: cabeceras({ Authorization: `Bearer ${anonKey}` }), body: JSON.stringify({ auth_code: code, code_verifier: v }) }));
    },
    async renueva() {
      if (!session) throw new Error('Sin sesion');
      return guarda(await pide('/auth/v1/token?grant_type=refresh_token', { method: 'POST', headers: cabeceras({ Authorization: `Bearer ${anonKey}` }), body: JSON.stringify({ refresh_token: session.refresh_token }) }));
    },
    usuario() { return pide('/auth/v1/user', { headers: cabeceras() }); },
    async cierra() { if (session) { try { await pide('/auth/v1/logout', { method: 'POST', headers: cabeceras() }); } finally { session = null; } } },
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
    select(tabla, consulta = '') {
      if (!/^[a-z_][a-z0-9_]{0,62}$/.test(tabla)) throw new Error('Nombre de tabla no valido');
      return pide(`/rest/v1/${tabla}${consulta ? '?' + consulta : ''}`, { headers: cabeceras() });
    }
  };
}
