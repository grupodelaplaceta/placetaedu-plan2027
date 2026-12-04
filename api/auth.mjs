// Una sola función para todo /api/auth/* (el plan Hobby de Vercel admite 12 funciones por despliegue).
// vercel.json reescribe /api/auth/<ruta> a /api/auth?ruta=<ruta>; aquí se reconstruye la URL original
// y se delega en el manejador de api/_lib/rutas/auth/, así cada ruta se comporta igual que antes.
import * as callback from './_lib/rutas/auth/callback.mjs';
import * as google from './_lib/rutas/auth/google.mjs';
import * as mfa from './_lib/rutas/auth/mfa.mjs';
import * as placetaid from './_lib/rutas/auth/placetaid.mjs';
import * as placetaidVuelta from './_lib/rutas/auth/placetaid/callback.mjs';
import * as sesion from './_lib/rutas/auth/sesion.mjs';

export const RUTAS = {
  callback, google, mfa, placetaid, sesion,
  'placetaid/callback': placetaidVuelta,
};

export function rutaDe(url) {
  const q = url.searchParams.get('ruta');
  if (q) return q.replace(/^\/+|\/+$/g, '');
  const m = /^\/api\/auth\/(.+?)\/?$/.exec(url.pathname);
  return m ? m[1] : '';
}

export async function despacha(request) {
  const url = new URL(request.url);
  const ruta = rutaDe(url);
  const mod = Object.hasOwn(RUTAS, ruta) ? RUTAS[ruta] : null;
  if (!mod) return new Response(JSON.stringify({ error: 'no_encontrado' }), { status: 404, headers: { 'Content-Type': 'application/json' } });
  const metodo = request.method === 'HEAD' ? 'GET' : request.method;
  const fn = mod[metodo];
  if (!fn) return new Response(JSON.stringify({ error: 'metodo_no_permitido' }), { status: 405, headers: { 'Content-Type': 'application/json', Allow: ['GET', 'POST'].filter((m) => mod[m]).join(', ') } });
  url.searchParams.delete('ruta');
  url.pathname = `/api/auth/${ruta}`;
  const init = { method: request.method, headers: request.headers, redirect: 'manual' };
  if (!['GET', 'HEAD'].includes(request.method)) init.body = await request.text();
  return fn(new Request(url, init));
}

export const GET = despacha;
export const POST = despacha;
