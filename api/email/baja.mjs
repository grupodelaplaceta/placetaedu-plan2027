// Baja de recordatorios o de novedades (tipo=news). GET muestra una confirmacion (los escaneres de correo abren enlaces: GET no cambia nada);
// POST (formulario o "One-Click" de List-Unsubscribe-Post) aplica la baja.
import { cabecerasServidor, servidorConfigurado } from '../_lib/supabase.mjs';
import { verifica } from '../_lib/email/tokens.mjs';

const pag = (titulo, cuerpo, status = 200) => new Response(`<!DOCTYPE html><html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex"><title>${titulo} · PlacetaEDU</title><link rel="stylesheet" href="/css/app.css"></head><body><main class="doc"><h1>${titulo}</h1>${cuerpo}</main></body></html>`,
  { status, headers: { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'Content-Security-Policy': "default-src 'none'; style-src 'self'; img-src 'self' data:; form-action 'self'; frame-ancestors 'none'", 'X-Content-Type-Options': 'nosniff' } });
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch) {
  const url = new URL(request.url), u = url.searchParams.get('u'), t = url.searchParams.get('t');
  const news = url.searchParams.get('tipo') === 'news';
  if (!verifica(u, t, env.EMAIL_LINK_SECRET, news ? 'news' : 'reminders')) return pag('Enlace no válido', '<p>El enlace no es válido o ha caducado. Puedes gestionar tus avisos desde tu campus.</p>', 400);
  if (request.method === 'GET' && news) return pag('¿Dejar de recibir novedades?', `<p>Dejarás de recibir novedades y promociones. Seguirás recibiendo los avisos de tus cursos.</p><form method="post" action="/api/email/baja?u=${esc(u)}&amp;t=${esc(t)}&amp;tipo=news"><p><button class="btn main" type="submit">Sí, darme de baja</button></p></form>`);
  if (request.method === 'GET') return pag('¿Dejar de recibir recordatorios?', `<p>Dejarás de recibir los recordatorios por inactividad. Seguirás recibiendo los avisos importantes de tus cursos (certificados, altas y notas).</p><form method="post" action="/api/email/baja?u=${esc(u)}&amp;t=${esc(t)}"><p><button class="btn main" type="submit">Sí, dejar de recibirlos</button></p></form>`);
  if (request.method !== 'POST') return new Response(null, { status: 405, headers: { Allow: 'GET, POST' } });
  const base = String(env.PUBLIC_SUPABASE_URL || '').replace(/\/$/, '');
  if (!servidorConfigurado(env)) return pag('Servicio no disponible', '<p>Inténtalo más tarde.</p>', 503);
  const r = await fetchImpl(`${base}/rest/v1/rpc/${news ? 'email_set_news' : 'email_set_reminders'}`, { method: 'POST', headers: cabecerasServidor(env, { 'Content-Type': 'application/json' }), body: JSON.stringify({ uid: u, activo: false }) });
  return r.ok ? pag('Listo', news ? '<p>Ya no recibirás novedades ni promociones. Puedes volver a activarlas desde tu campus.</p>' : '<p>Ya no recibirás recordatorios por inactividad. Puedes volver a activarlos desde tu campus.</p>') : pag('No se pudo completar', '<p>Inténtalo de nuevo más tarde.</p>', 502);
}
export const GET = (r) => handle(r);
export const POST = (r) => handle(r);
