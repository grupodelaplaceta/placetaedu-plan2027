// Constructor de mensajes MIME (RFC 5322 / 2045 / 2047) sin dependencias, para la API de Gmail.
import { randomBytes } from 'node:crypto';

export const b64url = (b) => Buffer.from(b).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const EMAIL = /^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]{1,64}@[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$/;
const sinSaltos = (v, campo) => { if (/[\r\n\0]/.test(v)) throw new Error(`Cabecera no valida (${campo})`); return v; };
const wrap = (b64) => b64.replace(/.{1,76}/g, '$&\r\n').trimEnd();

// Texto no ASCII -> palabras codificadas "=?UTF-8?B?...?=" de maximo 75 caracteres
export function encodeHeader(v, campo = 'cabecera') {
  sinSaltos(v, campo);
  if (/^[\x20-\x7e]*$/.test(v)) return v;
  const trozos = []; let actual = '';
  for (const ch of v) { if (Buffer.byteLength(actual + ch) > 42) { trozos.push(actual); actual = ''; } actual += ch; }
  if (actual) trozos.push(actual);
  return trozos.map((t) => `=?UTF-8?B?${Buffer.from(t).toString('base64')}?=`).join('\r\n ');
}
export function direccion(nombre, email) {
  if (!EMAIL.test(email || '')) throw new Error('Direccion de correo no valida');
  if (!nombre) return email;
  const n = sinSaltos(nombre, 'nombre');
  return /^[\x20-\x7e]*$/.test(n) ? `"${n.replace(/["\\]/g, '\\$&')}" <${email}>` : `${encodeHeader(n)} <${email}>`;
}
export function parseFrom(valor) {          // "Nombre <a@b.c>" o "a@b.c"
  const m = /^\s*(?:"?([^"<]*?)"?\s*)?<([^>]+)>\s*$/.exec(valor || '');
  return m ? { nombre: m[1] || '', email: m[2] } : { nombre: '', email: (valor || '').trim() };
}

export function buildMime({ from, to, subject, text, html, attachments = [], headers = {} }) {
  const f = parseFrom(from), t = parseFrom(to);
  const alt = `alt_${randomBytes(9).toString('hex')}`, mix = `mix_${randomBytes(9).toString('hex')}`;
  const cab = [
    `From: ${direccion(f.nombre, f.email)}`, `To: ${direccion(t.nombre, t.email)}`, `Subject: ${encodeHeader(subject, 'asunto')}`,
    `Date: ${new Date().toUTCString().replace('GMT', '+0000')}`, 'MIME-Version: 1.0'
  ];
  for (const [k, v] of Object.entries(headers)) { if (!/^[A-Za-z][A-Za-z0-9-]*$/.test(k)) throw new Error('Nombre de cabecera no valido'); cab.push(`${k}: ${sinSaltos(String(v), k)}`); }
  const parte = (tipo, cuerpo) => `Content-Type: ${tipo}; charset="UTF-8"\r\nContent-Transfer-Encoding: base64\r\n\r\n${wrap(Buffer.from(cuerpo, 'utf8').toString('base64'))}\r\n`;
  const cuerpoAlt = `--${alt}\r\n${parte('text/plain', text)}--${alt}\r\n${parte('text/html', html)}--${alt}--\r\n`;
  let msg;
  if (!attachments.length) msg = [...cab, `Content-Type: multipart/alternative; boundary="${alt}"`, '', cuerpoAlt].join('\r\n');
  else {
    const adj = attachments.map((a) => {
      const nombre = sinSaltos(a.filename, 'adjunto').replace(/[^\w.\- ()áéíóúñÁÉÍÓÚÑüÜ]/g, '_');
      return `--${mix}\r\nContent-Type: ${sinSaltos(a.contentType, 'tipo')}; name="${encodeHeader(nombre)}"\r\nContent-Disposition: attachment; filename="${encodeHeader(nombre)}"\r\nContent-Transfer-Encoding: base64\r\n\r\n${wrap(Buffer.from(a.data).toString('base64'))}\r\n`;
    }).join('');
    msg = [...cab, `Content-Type: multipart/mixed; boundary="${mix}"`, '', `--${mix}\r\nContent-Type: multipart/alternative; boundary="${alt}"\r\n\r\n${cuerpoAlt}`, adj + `--${mix}--\r\n`].join('\r\n');
  }
  return msg;
}
export const rawGmail = (mime) => b64url(Buffer.from(mime, 'utf8'));
