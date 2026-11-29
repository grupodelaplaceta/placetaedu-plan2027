// Cliente minimo de la API de Gmail (solo envio) con OAuth2 por token de refresco. Credenciales solo desde el entorno.
//   GMAIL_CLIENT_ID, GMAIL_CLIENT_SECRET, GMAIL_REFRESH_TOKEN, GMAIL_SENDER ("PlacetaEDU <correo@dominio>")
// Ambito necesario: https://www.googleapis.com/auth/gmail.send
export class QuotaError extends Error { constructor(m) { super(m); this.name = 'QuotaError'; } }
export class AuthError extends Error { constructor(m) { super(m); this.name = 'AuthError'; } }
export class SendError extends Error { constructor(m, { status = 0, retry = false } = {}) { super(m); this.name = 'SendError'; this.status = status; this.retry = retry; } }

const TOKEN_URL = 'https://oauth2.googleapis.com/token';
const SEND_URL = 'https://gmail.googleapis.com/gmail/v1/users/me/messages/send';
const CUOTA = new Set(['rateLimitExceeded', 'userRateLimitExceeded', 'dailyLimitExceeded', 'quotaExceeded']);
const PLAZO = 15000;   // ms maximos por peticion a Google
const esperar = (ms) => new Promise((r) => setTimeout(r, ms));

export function gmailConfigurado(env) { return !!(env.GMAIL_CLIENT_ID && env.GMAIL_CLIENT_SECRET && env.GMAIL_REFRESH_TOKEN && env.GMAIL_SENDER); }

export function createGmail(env, { fetchImpl = globalThis.fetch, sleep = esperar, ahora = () => Date.now() } = {}) {
  if (!gmailConfigurado(env)) throw new AuthError('Faltan credenciales de Gmail en el entorno');
  let token = null, caduca = 0;
  async function accessToken(forzar = false) {
    if (!forzar && token && ahora() < caduca - 60000) return token;
    const r = await fetchImpl(TOKEN_URL, { method: 'POST', signal: AbortSignal.timeout(PLAZO), headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ client_id: env.GMAIL_CLIENT_ID, client_secret: env.GMAIL_CLIENT_SECRET, refresh_token: env.GMAIL_REFRESH_TOKEN, grant_type: 'refresh_token' }) });
    const d = await r.json().catch(() => ({}));
    if (!r.ok || !d.access_token) throw new AuthError(`No se pudo renovar el acceso a Gmail (${d.error || r.status})`);
    token = d.access_token; caduca = ahora() + (d.expires_in || 3600) * 1000; return token;
  }
  async function send(raw) {
    let renovado = false;
    for (let intento = 0; intento < 4; intento++) {
      let r;
      try { r = await fetchImpl(SEND_URL, { method: 'POST', signal: AbortSignal.timeout(PLAZO), headers: { Authorization: `Bearer ${await accessToken()}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ raw }) }); }
      catch (e) { if (e instanceof AuthError) throw e; if (intento === 3) throw new SendError('Sin conexion con Gmail', { retry: true }); await sleep(1000 * 2 ** intento); continue; }
      if (r.ok) { const d = await r.json(); return { id: d.id, threadId: d.threadId }; }
      const d = await r.json().catch(() => ({})), motivo = d.error && d.error.errors && d.error.errors[0] && d.error.errors[0].reason, msg = (d.error && d.error.message) || `HTTP ${r.status}`;
      if (r.status === 401 && !renovado) { renovado = true; await accessToken(true); continue; }
      if (r.status === 403 && CUOTA.has(motivo)) throw new QuotaError(`Limite de Gmail alcanzado (${motivo})`);
      if (r.status === 429) throw new QuotaError('Gmail pide esperar (429)');
      // 401 o 403 que no son de cupo: es la configuracion (permiso, API desactivada, cuenta), no este correo. Se para sin descartar la cola.
      if (r.status === 401 || r.status === 403) throw new AuthError(`Gmail rechaza el acceso (${motivo || r.status}): ${msg}`.slice(0, 300));
      if (r.status >= 500) { if (intento === 3) throw new SendError(msg, { status: r.status, retry: true }); await sleep(1000 * 2 ** intento); continue; }
      throw new SendError(msg, { status: r.status, retry: false });
    }
    throw new SendError('No se pudo enviar', { retry: true });
  }
  return { send, accessToken };
}
