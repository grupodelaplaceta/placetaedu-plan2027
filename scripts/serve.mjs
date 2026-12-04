// Servidor local de desarrollo: sirve dist/ y las funciones /pathways y /api/auth como en Vercel. Uso: npm run build && npm run serve
import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';
import { join, dirname, extname, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { handle } from '../api/pathways.mjs';
import { handle as google } from '../api/_lib/rutas/auth/google.mjs';
import { handle as callback } from '../api/_lib/rutas/auth/callback.mjs';
import { handle as sesion } from '../api/_lib/rutas/auth/sesion.mjs';
import { handle as mfa } from '../api/_lib/rutas/auth/mfa.mjs';
import { handle as placetaid } from '../api/_lib/rutas/auth/placetaid.mjs';
import { handle as placetaidVuelta } from '../api/_lib/rutas/auth/placetaid/callback.mjs';
import { handle as cuenta } from '../api/cuenta.mjs';
import { handle as postbecas } from '../api/postbecas.mjs';

const AUTH = { 'auth/google': google, 'auth/callback': callback, 'auth/sesion': sesion, 'auth/mfa': mfa, 'auth/placetaid': placetaid, 'auth/placetaid/callback': placetaidVuelta, cuenta, postbecas };

const DIST = join(dirname(fileURLToPath(import.meta.url)), '..', 'dist');
const TIPOS = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json; charset=utf-8', '.svg': 'image/svg+xml', '.png': 'image/png', '.woff2': 'font/woff2', '.pdf': 'application/pdf', '.txt': 'text/plain; charset=utf-8', '.webmanifest': 'application/manifest+json' };

export function servidor(env = process.env) {
  return createServer(async (req, res) => {
    try {
      const origen = `http://${req.headers.host || 'localhost'}`, url = new URL(req.url, origen);
      const a = /^\/api\/(auth\/(?:google|callback|sesion|mfa|placetaid(?:\/callback)?)|cuenta|postbecas)$/.exec(url.pathname);
      if (a) {
        const r = await AUTH[a[1]](new Request(url, { method: req.method, headers: req.headers, ...(req.method === 'POST' ? { body: Buffer.concat(await req.toArray()).subarray(0, 4096) } : {}) }), env);
        const cookies = r.headers.getSetCookie();
        res.writeHead(r.status, { ...Object.fromEntries(r.headers), ...(cookies.length ? { 'set-cookie': cookies } : {}) });
        return res.end(Buffer.from(await r.arrayBuffer()));
      }
      const m = /^\/(?:api\/)?pathways(?:\/([^/]+))?$/.exec(url.pathname);
      if (m) {
        if (m[1]) url.searchParams.set('slug', m[1]);
        const r = await handle(new Request(url, { method: req.method, headers: req.headers }), env);
        res.writeHead(r.status, Object.fromEntries(r.headers));
        return res.end(Buffer.from(await r.arrayBuffer()));
      }
      const ruta = resolve(DIST, '.' + decodeURIComponent(url.pathname === '/' ? '/index.html' : url.pathname));
      if (!ruta.startsWith(DIST + sep)) throw new Error('fuera de dist');
      const cuerpo = await readFile(ruta);
      // CORS abierto solo para el componente, las portadas y la especificacion (publicos).
      res.writeHead(200, { 'Content-Type': TIPOS[extname(ruta)] || 'application/octet-stream', ...(/^\/(embed|covers|openapi)\//.test(url.pathname) ? { 'Access-Control-Allow-Origin': '*' } : {}) });
      res.end(cuerpo);
    } catch { res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' }); res.end('No encontrado'); }
  });
}
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const puerto = Number(process.env.PORT) || 3000;
  servidor().listen(puerto, '127.0.0.1', () => console.log(`http://localhost:${puerto}  ·  API: /pathways  ·  Ejemplo: /demo/placeta-joven.html`));
}
