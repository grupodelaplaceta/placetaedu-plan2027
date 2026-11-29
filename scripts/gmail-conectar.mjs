// Conecta la cuenta emisora de Gmail y guarda el token de refresco en .env.local (ignorado por git). Se ejecuta en tu ordenador.
// Necesita GMAIL_CLIENT_ID y GMAIL_CLIENT_SECRET de un cliente OAuth de tipo "Aplicacion de escritorio".
//   npm run gmail:conectar
// Usa el flujo de bucle local con PKCE. No imprime ningun secreto.
import { createServer } from 'node:http';
import { createHash, randomBytes } from 'node:crypto';
import { readFile, writeFile, chmod } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';

export const AMBITO = 'https://www.googleapis.com/auth/gmail.send';
const azar = (n) => randomBytes(n).toString('base64url');

export function urlAutorizacion({ clientId, redirect, estado, verificador }) {
  return 'https://accounts.google.com/o/oauth2/v2/auth?' + new URLSearchParams({ client_id: clientId, redirect_uri: redirect, response_type: 'code', scope: AMBITO,
    access_type: 'offline', prompt: 'consent', state: estado, code_challenge: createHash('sha256').update(verificador).digest('base64url'), code_challenge_method: 'S256' });
}
export async function canjea({ clientId, clientSecret, code, redirect, verificador }, fetchImpl = fetch) {
  const r = await fetchImpl('https://oauth2.googleapis.com/token', { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ client_id: clientId, client_secret: clientSecret, code, redirect_uri: redirect, code_verifier: verificador, grant_type: 'authorization_code' }) });
  const d = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(`Google no ha aceptado la autorizacion (${d.error || r.status})`);
  if (!String(d.scope || '').split(' ').includes(AMBITO)) throw new Error('No se ha concedido el permiso para enviar correo');
  if (!d.refresh_token) throw new Error('Google no ha devuelto token de refresco');
  return d.refresh_token;
}
// Sustituye o anade variables conservando el resto del archivo. Con soloSiFalta no pisa un valor existente.
export function ponVariables(texto, valores, soloSiFalta = {}) {
  const lineas = texto.split('\n').filter((l, i, t) => !(i === t.length - 1 && l === ''));
  const pon = (k, v, pisa) => {
    if (/[\r\n]/.test(v)) throw new Error('Valor no valido');
    const i = lineas.findIndex((l) => l.startsWith(`${k}=`));
    if (i < 0) lineas.push(`${k}=${v}`); else if (pisa || lineas[i] === `${k}=`) lineas[i] = `${k}=${v}`;
  };
  for (const [k, v] of Object.entries(valores)) pon(k, v, true);
  for (const [k, v] of Object.entries(soloSiFalta)) pon(k, v, false);
  return lineas.join('\n') + '\n';
}

async function principal() {
  const { GMAIL_CLIENT_ID: clientId, GMAIL_CLIENT_SECRET: clientSecret } = process.env;
  if (!clientId || !clientSecret) throw new Error('Escribe GMAIL_CLIENT_ID y GMAIL_CLIENT_SECRET en .env.local y vuelve a ejecutarlo (ver docs/EMAIL.md).');
  const estado = azar(24), verificador = azar(48);
  const servidor = createServer();
  await new Promise((ok, mal) => servidor.once('error', mal).listen(0, '127.0.0.1', ok));
  const redirect = `http://127.0.0.1:${servidor.address().port}`;
  console.log(`\nAbre esta direccion en tu navegador y entra con la cuenta que enviara los correos:\n\n${urlAutorizacion({ clientId, redirect, estado, verificador })}\n`);
  let plazo;
  try {
    const code = await new Promise((ok, mal) => {
      plazo = setTimeout(() => mal(new Error('Se ha agotado el tiempo de espera (5 minutos)')), 300000);
      servidor.on('request', (req, res) => {
        const q = new URL(req.url, redirect).searchParams;
        if (q.get('state') !== estado) { res.writeHead(404).end(); return; }
        res.writeHead(200, { 'Content-Type': 'text/plain; charset=utf-8', Connection: 'close' }).end('Hecho. Vuelve a la terminal.');
        if (q.get('code')) ok(q.get('code')); else mal(new Error(`Autorizacion cancelada (${q.get('error') || 'sin codigo'})`));
      });
    });
    const token = await canjea({ clientId, clientSecret, code, redirect, verificador });
    const actual = await readFile('.env.local', 'utf8').catch((e) => { if (e.code === 'ENOENT') return ''; throw e; });
    await writeFile('.env.local', ponVariables(actual, { GMAIL_REFRESH_TOKEN: token }, { CRON_SECRET: azar(32), EMAIL_LINK_SECRET: azar(32) }), { mode: 0o600 });
    await chmod('.env.local', 0o600);
    console.log('Conectado. El token esta en .env.local (no lo subas a git ni lo pegues en un chat).\nSiguiente paso: npm run gmail:probar -- --a tu@correo');
  } finally { clearTimeout(plazo); servidor.close(); }
}
if (import.meta.url === pathToFileURL(process.argv[1] || '').href) principal().catch((e) => { console.error(e.message); process.exitCode = 1; });
