// Configuracion desde variables de entorno (solo servidor). Nombres en .env.example; valores nunca en el repositorio.
const OBLIGATORIAS = ['MS_TENANT_ID', 'MS_CLIENT_ID', 'MS_CLIENT_SECRET', 'OFFICE_TEMP_SKU', 'SUPABASE_URL', 'SUPABASE_SERVICE_ROLE_KEY'];

export function leerConfig(env = process.env) {
  const faltan = OBLIGATORIAS.filter((k) => !env[k]);
  if (faltan.length) throw new Error('Faltan variables de entorno: ' + faltan.join(', '));
  const dominio = (env.OFFICE_TEMP_DOMAIN || 'edu.laplaceta.org').toLowerCase();
  if (!/^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(dominio)) throw new Error('OFFICE_TEMP_DOMAIN no valido');
  const planes = (env.OFFICE_TEMP_DISABLED_PLANS ?? 'EXCHANGE_S_STANDARD,SHAREPOINTSTANDARD').split(',').map((s) => s.trim()).filter(Boolean);
  return {
    graph: { tenantId: env.MS_TENANT_ID, clientId: env.MS_CLIENT_ID, clientSecret: env.MS_CLIENT_SECRET },
    supabase: { url: env.SUPABASE_URL, serviceRoleKey: env.SUPABASE_SERVICE_ROLE_KEY },
    servicio: {
      dominio,
      sku: env.OFFICE_TEMP_SKU,
      planesDeshabilitados: planes,
      usageLocation: env.OFFICE_TEMP_USAGE_LOCATION || 'ES',
      purgar: env.OFFICE_TEMP_PURGE !== 'false',
      correoBaja: env.OFFICE_TEMP_GOODBYE_EMAIL === 'true',
      urlOffice: 'https://www.office.com'
    }
  };
}
