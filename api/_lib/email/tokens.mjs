// Enlaces de baja de recordatorios firmados (HMAC-SHA256). El secreto vive en EMAIL_LINK_SECRET.
import { createHmac, timingSafeEqual } from 'node:crypto';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const firma = (uid, secreto) => createHmac('sha256', secreto).update(`reminders:${uid}`).digest('hex').slice(0, 40);
export function urlBaja(site, uid, secreto) {
  if (!UUID.test(uid) || !secreto) throw new Error('No se puede firmar el enlace de baja');
  return `${site.replace(/\/$/, '')}/api/email/baja?u=${uid}&t=${firma(uid, secreto)}`;
}
export function verifica(uid, t, secreto) {
  if (!secreto || !UUID.test(uid || '') || !/^[0-9a-f]{40}$/.test(t || '')) return false;
  const a = Buffer.from(firma(uid, secreto)), b = Buffer.from(t);
  return a.length === b.length && timingSafeEqual(a, b);
}
