// Laboratorios corregidos automaticamente a partir de un libro .xlsx (de momento LAB-EXC-01).
//   POST /api/laboratorio?actividad=<uuid>   cuerpo: el archivo .xlsx tal cual (maximo 2 MB)
// El servidor comprueba la matricula, recalcula el libro, aplica la rubrica y guarda el intento (mejor nota).
// El archivo no se guarda: solo su huella SHA-256, para detectar entregas copiadas entre personas.
import { createHash } from 'node:crypto';
import { configurado, json, rpc, sitio } from './_lib/auth/comun.mjs';
import { sesionDe } from './_lib/placeta/comun.mjs';
import { LIMITES } from './_lib/lab/xlsx.mjs';
import { corrige, LAB } from './_lib/lab/presupuesto.mjs';

const CORRECTORES = { [LAB]: corrige };
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const MENSAJES = {
  no_es_xlsx: 'El archivo no es un libro de Excel (.xlsx). Guárdalo como «Libro de Excel» y vuelve a subirlo.',
  archivo_grande: 'El archivo es demasiado grande (máximo 2 MB).',
  zip_danado: 'El archivo está dañado o no se puede leer. Vuelve a guardarlo y súbelo de nuevo.',
  zip_no_soportado: 'El archivo usa un formato de compresión no admitido. Guárdalo de nuevo como .xlsx.',
  demasiadas_entradas: 'El archivo tiene una estructura no admitida.',
  demasiadas_celdas: 'El libro tiene demasiadas celdas para este laboratorio.',
};

async function leeCuerpo(request) {
  const declarado = Number(request.headers.get('content-length') || 0);
  if (declarado > LIMITES.archivo) return null;
  const lector = request.body?.getReader();
  if (!lector) return Buffer.alloc(0);
  const trozos = []; let total = 0;
  for (;;) {
    const { done, value } = await lector.read();
    if (done) break;
    total += value.length;
    if (total > LIMITES.archivo) { await lector.cancel().catch(() => {}); return null; }
    trozos.push(value);
  }
  return Buffer.concat(trozos);
}

export async function handle(request, env = process.env, fetchImpl = globalThis.fetch) {
  if (request.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
  if (!configurado(env)) return json({ error: 'not_configured' }, 503);
  if (request.headers.get('origin') !== sitio(env)) return json({ error: 'forbidden' }, 403);
  const hash = sesionDe(request, env);
  if (!hash) return json({ error: 'sin_sesion' }, 401);
  const aid = new URL(request.url).searchParams.get('actividad') || '';
  if (!UUID.test(aid)) return json({ error: 'actividad_no_valida' }, 400);
  try {
    const tipo = await rpc(env, 'lab_xlsx_contexto', { hash, aid }, fetchImpl);
    const corrector = CORRECTORES[tipo];
    if (!corrector) return json({ error: 'sin_corrector' }, 422);
    const buf = await leeCuerpo(request);
    if (!buf) return json({ error: 'archivo_grande', mensaje: MENSAJES.archivo_grande }, 413);
    let resultado;
    try { resultado = corrector(buf); } catch (e) {
      if (e.codigo) return json({ error: e.codigo, mensaje: MENSAJES[e.codigo] || MENSAJES.no_es_xlsx }, 422);
      throw e;
    }
    const sha = createHash('sha256').update(buf).digest('hex');
    const detalle = resultado.criterios.map(({ id, criterio, max, puntos, detalle: d }) => ({ id, criterio, max, puntos, detalle: d }));
    const guardado = await rpc(env, 'lab_xlsx_registra', { hash, aid, nota: resultado.nota, detalle, sha }, fetchImpl);
    return json({ ...resultado, guardado });
  } catch (e) {
    const m = String(e.message);
    if (/ P0001 /.test(m)) return json({ error: 'rechazada', mensaje: m.split(/ P0001 /)[1] }, 429);
    if (/ P0002 /.test(m)) return json({ error: 'sin_corrector' }, 422);
    if (/ (42501|28000) /.test(m)) return json({ error: 'forbidden', mensaje: 'No estás matriculado en este curso o tu sesión ha caducado.' }, 403);
    console.error('laboratorio:', m.slice(0, 200));
    return json({ error: 'fallo_interno' }, 500);
  }
}
export const POST = (r) => handle(r);
