// Envio de los correos de la cuenta temporal por Gmail, al momento y sin pasar por email_outbox:
// el de alta lleva la contrasena inicial y no debe quedar guardado en la base de datos.
import { createGmail } from '../email/gmail.mjs';
import { buildMime, rawGmail } from '../email/mime.mjs';

const escapa = (t) => String(t).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
export const htmlDe = (texto) => `<!doctype html><html lang="es"><body><p>${escapa(texto).replace(/\n\n/g, '</p><p>').replace(/\n/g, '<br>')}</p></body></html>`;

export function crearCorreo(env, deps = {}) {
  let gmail = null;
  return async function correo({ para, asunto, texto, adjuntos = [] }) {
    gmail ||= createGmail(env, deps);
    await gmail.send(rawGmail(buildMime({ from: env.GMAIL_SENDER, to: para, subject: asunto, text: texto, html: htmlDe(texto),
      attachments: adjuntos.map((a) => ({ filename: a.nombre, contentType: a.tipo, data: a.contenido })) })));
  };
}
