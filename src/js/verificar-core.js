// Logica de verificacion de certificados, sin DOM para poder probarla.
export const normaliza = (s) => String(s || '').replace(/\s+/g, '').toUpperCase();
export const valido = (c) => /^PEDU-\d{4}-[0-9A-F]{6}$/.test(c);

// buscar(codigo) devuelve las filas de verify_certificate (vacio si no existe).
export async function verifica(entrada, buscar) {
  const codigo = normaliza(entrada);
  if (!valido(codigo)) return { estado: 'formato' };
  let filas;
  try { filas = await buscar(codigo); } catch { return { estado: 'error' }; }
  if (!Array.isArray(filas)) return { estado: 'error' };
  const f = filas[0];
  if (!f) return { estado: 'inexistente' };
  return { estado: f.valid === true ? 'valido' : 'revocado', titular: f.holder_name, curso: f.course_title, fecha: String(f.issued_at).slice(0, 10) };
}

export const MENSAJES = {
  formato: 'El código tiene la forma PEDU-AAAA-XXXXXX. Revísalo.',
  error: 'No se pudo comprobar ahora. Inténtalo de nuevo en unos minutos.',
  inexistente: 'No existe ningún certificado con ese código.',
  valido: 'Certificado auténtico y vigente.',
  revocado: 'Este certificado fue revocado y ya no es válido.'
};
