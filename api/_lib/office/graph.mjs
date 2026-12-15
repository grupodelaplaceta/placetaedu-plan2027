// Conector minimo de Microsoft Graph (v1.0) sin dependencias: token de aplicacion, reintentos y operaciones
// de usuarios y licencias. Solo se usa en servidor. Permisos y configuracion del tenant: docs/OFFICE-TEMP.md.
const GRAPH = 'https://graph.microsoft.com/v1.0';
const PLAZO = 15000; // ms maximos por peticion a Microsoft
const REINTENTABLE = new Set([408, 429, 500, 502, 503, 504]);

export class GraphError extends Error {
  constructor(status, code, message) { super(`Graph ${status} ${code}: ${message}`); this.status = status; this.code = code; }
}

const esperar = (ms) => new Promise((r) => setTimeout(r, ms));

/**
 * @param {{ tenantId: string, clientId: string, clientSecret: string, fetch?: typeof fetch,
 *           maxIntentos?: number, baseMs?: number, dormir?: (ms: number) => Promise<void> }} cfg
 */
export function crearGraph({ tenantId, clientId, clientSecret, fetch: f = globalThis.fetch, maxIntentos = 5, baseMs = 500, dormir = esperar }) {
  let token = null, caduca = 0;

  async function obtenerToken() {
    if (token && Date.now() < caduca - 60_000) return token;
    const body = new URLSearchParams({ client_id: clientId, client_secret: clientSecret, grant_type: 'client_credentials', scope: 'https://graph.microsoft.com/.default' });
    const r = await f(`https://login.microsoftonline.com/${encodeURIComponent(tenantId)}/oauth2/v2.0/token`, { method: 'POST', body, signal: AbortSignal.timeout(PLAZO) });
    const j = await r.json().catch(() => ({}));
    if (!r.ok || !j.access_token) throw new GraphError(r.status, j.error || 'token', 'no se pudo obtener el token de aplicacion');
    token = j.access_token; caduca = Date.now() + (Number(j.expires_in) || 3600) * 1000;
    return token;
  }

  // Reintenta throttling (429), errores transitorios y fallos de red con backoff exponencial y Retry-After.
  async function pedir(metodo, ruta, cuerpo) {
    for (let intento = 1; ; intento++) {
      let r;
      try {
        r = await f(GRAPH + ruta, {
          method: metodo, signal: AbortSignal.timeout(PLAZO),
          headers: { authorization: `Bearer ${await obtenerToken()}`, ...(cuerpo ? { 'content-type': 'application/json' } : {}) },
          body: cuerpo ? JSON.stringify(cuerpo) : undefined
        });
      } catch (e) {
        if (e instanceof GraphError) throw e; // p. ej. credencial rechazada al pedir el token: no es un fallo de red
        if (intento >= maxIntentos) throw new GraphError(0, 'red', e.message);
        await dormir(baseMs * 2 ** (intento - 1));
        continue;
      }
      if (r.status === 401 && intento === 1) { token = null; continue; }
      if (REINTENTABLE.has(r.status) && intento < maxIntentos) {
        const ra = Number(r.headers.get('retry-after'));
        await dormir(Number.isFinite(ra) && ra > 0 ? ra * 1000 : baseMs * 2 ** (intento - 1));
        continue;
      }
      if (r.status === 204) return null;
      const j = await r.json().catch(() => null);
      if (!r.ok) throw new GraphError(r.status, j?.error?.code || 'desconocido', j?.error?.message || r.statusText || '');
      return j;
    }
  }

  const sinNoEncontrado = (p) => p.catch((e) => { if (e instanceof GraphError && e.status === 404) return null; throw e; });

  return {
    pedir,
    /** Devuelve { id, userPrincipalName } o null si no existe. */
    buscarUsuario: (upn) => sinNoEncontrado(pedir('GET', `/users/${encodeURIComponent(upn)}?$select=id,userPrincipalName`)),
    crearUsuario: ({ upn, nombre, password, usageLocation }) => pedir('POST', '/users', {
      accountEnabled: true,
      displayName: nombre,
      mailNickname: upn.split('@')[0].replace(/\./g, '_'),
      userPrincipalName: upn,
      usageLocation, // obligatorio para poder asignar licencia
      passwordProfile: { forceChangePasswordNextSignIn: true, password }
    }),
    cambiarPassword: (id, password) => pedir('PATCH', `/users/${encodeURIComponent(id)}`, { passwordProfile: { forceChangePasswordNextSignIn: true, password } }),
    /** Licencias del tenant: [{ skuId, skuPartNumber, libres, servicePlans: [{ servicePlanId, servicePlanName }] }] */
    async licencias() {
      const j = await pedir('GET', '/subscribedSkus?$select=skuId,skuPartNumber,prepaidUnits,consumedUnits,servicePlans');
      return (j?.value || []).map((s) => ({ skuId: s.skuId, skuPartNumber: s.skuPartNumber, libres: (s.prepaidUnits?.enabled || 0) - (s.consumedUnits || 0), servicePlans: s.servicePlans || [] }));
    },
    asignarLicencia: (id, skuId, disabledPlans) => pedir('POST', `/users/${encodeURIComponent(id)}/assignLicense`, { addLicenses: [{ skuId, disabledPlans }], removeLicenses: [] }),
    quitarLicencia: (id, skuId) => sinNoEncontrado(pedir('POST', `/users/${encodeURIComponent(id)}/assignLicense`, { addLicenses: [], removeLicenses: [skuId] })),
    /** Borra el usuario (va a la papelera 30 dias). null si ya no existia. */
    borrarUsuario: (id) => sinNoEncontrado(pedir('DELETE', `/users/${encodeURIComponent(id)}`)),
    /** Borrado definitivo desde la papelera (requiere User.DeleteRestore.All). */
    purgarUsuario: (id) => sinNoEncontrado(pedir('DELETE', `/directory/deletedItems/${encodeURIComponent(id)}`))
  };
}
