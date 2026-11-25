import config from './config.js';
import { createClient } from './supabase-lite.js';

const $ = (s) => document.querySelector(s);
const estado = $('#acceso-estado'), g = $('#login-google'), p = $('#login-placetaid'), fin = $('#cerrar-sesion');
const msg = (t, error = false) => { estado.textContent = t; estado.className = 'res ' + (error ? 'falta' : 'ok'); };

if (!config.supabaseUrl || !config.anonKey) {
  msg('El acceso se activará cuando se configure el servicio de cuentas.', true);
  g.disabled = true; p.disabled = true;
} else {
  const client = createClient({ url: config.supabaseUrl, anonKey: config.anonKey });
  const redirect = location.origin + location.pathname;
  const entra = async (prov) => { try { location.assign(await client.urlOAuth(prov, redirect)); } catch { msg('No se pudo iniciar el acceso. Inténtalo de nuevo.', true); } };
  g.addEventListener('click', () => entra('google'));
  if (config.placetaIdProvider) p.addEventListener('click', () => entra(config.placetaIdProvider)); else { p.disabled = true; p.title = 'PlacetaID aún no está configurado'; }
  fin.addEventListener('click', async () => { await client.cierra(); fin.hidden = true; g.hidden = false; p.hidden = false; msg('Sesión cerrada.'); });
  const code = new URLSearchParams(location.search).get('code');
  if (code) {
    history.replaceState(null, '', redirect);
    try { await client.canjeaCodigo(code); const u = await client.usuario(); msg('Sesión iniciada como ' + (u.email || 'tu cuenta') + '.'); g.hidden = true; p.hidden = true; fin.hidden = false; }
    catch { msg('No se pudo completar el acceso. Inténtalo de nuevo.', true); }
  }
}
