// TOTP (RFC 6238, SHA-1, 6 digitos, 30 s) y cifrado de la clave en reposo (AES-256-GCM). Sin dependencias.
import { createCipheriv, createDecipheriv, createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
const B32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
export function base32(buf) {
  let bits = 0, v = 0, s = '';
  for (const b of buf) { v = (v << 8) | b; bits += 8; while (bits >= 5) { bits -= 5; s += B32[(v >>> bits) & 31]; } }
  return bits ? s + B32[(v << (5 - bits)) & 31] : s;
}
export function codigo(secreto, paso) {
  const c = Buffer.alloc(8); c.writeBigUInt64BE(BigInt(paso));
  const h = createHmac('sha1', secreto).update(c).digest(), o = h[19] & 15;
  return String((h.readUInt32BE(o) & 0x7fffffff) % 1e6).padStart(6, '0');
}
// Devuelve el paso valido (actual, anterior o siguiente) posterior al ultimo usado, o null.
export function comprueba(secreto, intento, ultimo = 0, ahora = Date.now()) {
  if (!/^\d{6}$/.test(intento || '')) return null;
  const t = Math.floor(ahora / 30000);
  return [t - 1, t, t + 1].find((p) => p > ultimo && timingSafeEqual(Buffer.from(codigo(secreto, p)), Buffer.from(intento))) ?? null;
}
const clave = (env) => createHash('sha256').update(`placetaedu-mfa:${env.MFA_SECRET_KEY}`).digest();
export const mfaConfigurado = (env) => String(env.MFA_SECRET_KEY || '').length >= 32;
export function cifra(buf, uid, env) {
  const iv = randomBytes(12), c = createCipheriv('aes-256-gcm', clave(env), iv); c.setAAD(Buffer.from(uid));
  return Buffer.concat([iv, c.update(buf), c.final(), c.getAuthTag()]).toString('base64');
}
export function descifra(texto, uid, env) {
  const b = Buffer.from(texto, 'base64'), d = createDecipheriv('aes-256-gcm', clave(env), b.subarray(0, 12)); d.setAAD(Buffer.from(uid)); d.setAuthTag(b.subarray(-16));
  return Buffer.concat([d.update(b.subarray(12, -16)), d.final()]);
}
