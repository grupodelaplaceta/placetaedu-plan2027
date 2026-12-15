// Configuracion de las cuentas temporales de Office, solo desde el entorno del servidor. Nombres en .env.example.
// Supabase se configura como el resto de la API (api/_lib/supabase.mjs): base propia o esquema compartido.
import { servidorConfigurado } from '../supabase.mjs';

const MICROSOFT = ['MS_TENANT_ID', 'MS_CLIENT_ID', 'MS_CLIENT_SECRET', 'OFFICE_TEMP_SKU'];

export const officeConfigurado = (env) => MICROSOFT.every((k) => env[k]);

export function leerConfig(env = process.env) {
  const faltan = MICROSOFT.filter((k) => !env[k]);
  if (faltan.length) throw new Error('Faltan variables de entorno: ' + faltan.join(', '));
  if (!servidorConfigurado(env)) throw new Error('Falta la configuracion de Supabase en el entorno');
  const dominio = (env.OFFICE_TEMP_DOMAIN || 'edu.laplaceta.org').toLowerCase();
  if (!/^[a-z0-9-]+(\.[a-z0-9-]+)+$/.test(dominio)) throw new Error('OFFICE_TEMP_DOMAIN no valido');
  const planes = (env.OFFICE_TEMP_DISABLED_PLANS ?? 'EXCHANGE_S_STANDARD,TEAMS1').split(',').map((s) => s.trim()).filter(Boolean);
  return {
    graph: { tenantId: env.MS_TENANT_ID, clientId: env.MS_CLIENT_ID, clientSecret: env.MS_CLIENT_SECRET },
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
