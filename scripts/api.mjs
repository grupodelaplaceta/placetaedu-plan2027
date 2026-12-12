// API publica de solo lectura: JSON y portadas SVG estaticos generados en el build (sin servidor ni base de datos).
// Salida: dist/api/v1/{cursos.json, cursos/<slug>.json, programas/<id>.json, portadas/<slug>.svg, openapi.json}
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { glyphInner } from './covers.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
export const API_VERSION = '1.0.0';
export const ACCESO = {
  open: { etiqueta: 'Gratis', precio: 'Gratis · empieza cuando quieras' },
  convenio: { etiqueta: 'Con tu centro', precio: 'Matrícula simbólica de 1 € a 5 € por estudiante, según convenio' },
  cisco: { etiqueta: 'Cisco NetAcademy', precio: 'Matrícula Cisco: depende del tipo de curso' }
};
// Mismos colores que las miniaturas del campus (src/css/app.css: .k-a..k-d). El trazo es el tinte de marca.
export const TONO = { a: '#6c75ff', b: '#b9bdff', c: '#00a6d6', d: '#e4e5ff' };
const INK = '#1b0a5e';
const W = 640, H = 400;
const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

export function portadaSvg(c, roseta64) {
  const gl = Math.round(W * 0.34), gx = Math.round(W * 0.08), gy = Math.round((H - gl) / 2);
  const ro = Math.round(H * 0.74), rx = Math.round(W - W * 0.06 - ro), ry = Math.round((H - ro) / 2);
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}" role="img" aria-label="${esc(c.title)}">` +
    `<title>${esc(c.title)}</title><rect width="${W}" height="${H}" fill="${TONO[c.tone]}"/>` +
    `<image href="data:image/png;base64,${roseta64}" x="${rx}" y="${ry}" width="${ro}" height="${ro}"/>` +
    `<svg x="${gx}" y="${gy}" width="${gl}" height="${gl}" viewBox="0 0 100 100" fill="none" stroke="${INK}" stroke-width="5" stroke-linecap="round" stroke-linejoin="round">${glyphInner(c.glyph)}</svg></svg>\n`;
}

export function modelo(courses, programas) {
  const prog = new Map(programas.map((p) => [p.id, p]));
  const cursos = courses.map((c) => {
    const p = prog.get(c.programa);
    if (!p) throw new Error(`Curso ${c.slug}: programa desconocido (${c.programa})`);
    const a = ACCESO[c.modality];
    if (!a) throw new Error(`Curso ${c.slug}: acceso desconocido (${c.modality})`);
    return {
      id: c.slug, titulo: c.title, resumen: c.summary, horas: c.hours, destacado: Boolean(c.featured),
      programa: { id: p.id, nombre: p.nombre },
      acceso: { id: c.modality, etiqueta: a.etiqueta, precio: a.precio },
      portada: { url: `/api/v1/portadas/${c.slug}.svg`, ancho: W, alto: H, alt: `Portada del curso ${c.title}`, color: TONO[c.tone] },
      enlace: `/cursos.html#${c.slug}`
    };
  });
  return {
    version: API_VERSION,
    programas: programas.map((p) => ({ ...p, total: cursos.filter((c) => c.programa.id === p.id).length })),
    cursos
  };
}

const respuesta = (m, cursos, extra = {}) => ({ version: m.version, programas: m.programas, ...extra, total: cursos.length, cursos });

export function openapi() {
  const ok = (desc, ref) => ({ '200': { description: desc, content: { 'application/json': { schema: { $ref: ref } } } } });
  const pr = { type: 'string', enum: ['placeta-joven', 'administracion'] };
  return {
    openapi: '3.1.0',
    info: { title: 'PlacetaEDU · API pública de cursos', version: API_VERSION, description: 'Catálogo público y de solo lectura. Sin datos personales ni autenticación. Los ficheros son estáticos y se sirven con caché de CDN.' },
    servers: [{ url: '/' }],
    paths: {
      '/api/v1/cursos.json': { get: { summary: 'Todos los cursos', responses: ok('Catálogo completo', '#/components/schemas/Catalogo') } },
      '/api/v1/programas/{id}.json': { get: { summary: 'Cursos de un programa', parameters: [{ name: 'id', in: 'path', required: true, schema: pr }], responses: { ...ok('Cursos del programa', '#/components/schemas/Catalogo'), '404': { description: 'Programa desconocido' } } } },
      '/api/v1/cursos/{id}.json': { get: { summary: 'Un curso', parameters: [{ name: 'id', in: 'path', required: true, schema: { type: 'string' } }], responses: { ...ok('Curso', '#/components/schemas/Curso'), '404': { description: 'Curso desconocido' } } } },
      '/api/v1/portadas/{id}.svg': { get: { summary: 'Portada del curso (SVG plano, 640×400)', parameters: [{ name: 'id', in: 'path', required: true, schema: { type: 'string' } }], responses: { '200': { description: 'Imagen SVG', content: { 'image/svg+xml': { schema: { type: 'string' } } } } } } }
    },
    components: { schemas: {
      Programa: { type: 'object', required: ['id', 'nombre', 'descripcion', 'total'], properties: { id: pr, nombre: { type: 'string' }, descripcion: { type: 'string' }, total: { type: 'integer' } } },
      Curso: { type: 'object', required: ['id', 'titulo', 'resumen', 'horas', 'destacado', 'programa', 'acceso', 'portada', 'enlace'], properties: {
        id: { type: 'string' }, titulo: { type: 'string' }, resumen: { type: 'string' }, horas: { type: 'integer', description: 'Horas orientativas' }, destacado: { type: 'boolean' },
        programa: { type: 'object', properties: { id: pr, nombre: { type: 'string' } } },
        acceso: { type: 'object', properties: { id: { type: 'string', enum: Object.keys(ACCESO) }, etiqueta: { type: 'string' }, precio: { type: 'string' } } },
        portada: { type: 'object', properties: { url: { type: 'string' }, ancho: { type: 'integer' }, alto: { type: 'integer' }, alt: { type: 'string' }, color: { type: 'string' } } },
        enlace: { type: 'string' } } },
      Catalogo: { type: 'object', required: ['version', 'programas', 'total', 'cursos'], properties: { version: { type: 'string' }, programas: { type: 'array', items: { $ref: '#/components/schemas/Programa' } }, total: { type: 'integer' }, cursos: { type: 'array', items: { $ref: '#/components/schemas/Curso' } } } }
    } }
  };
}

export function buildApi(DIST, courses = JSON.parse(readFileSync(join(ROOT, 'src/data/courses.json'), 'utf8')), programas = JSON.parse(readFileSync(join(ROOT, 'src/data/programas.json'), 'utf8'))) {
  const roseta64 = readFileSync(join(ROOT, 'src/img/rosette-edu.png')).toString('base64');
  const base = join(DIST, 'api/v1');
  for (const d of ['cursos', 'programas', 'portadas']) mkdirSync(join(base, d), { recursive: true });
  const m = modelo(courses, programas);
  const json = (f, o) => writeFileSync(join(base, f), JSON.stringify(o));
  json('cursos.json', respuesta(m, m.cursos));
  for (const p of m.programas) json(`programas/${p.id}.json`, respuesta(m, m.cursos.filter((c) => c.programa.id === p.id), { programa: p.id }));
  for (const c of m.cursos) json(`cursos/${c.id}.json`, c);
  for (const c of courses) writeFileSync(join(base, `portadas/${c.slug}.svg`), portadaSvg(c, roseta64));
  json('openapi.json', openapi());
  return { cursos: m.cursos.length, programas: m.programas.length };
}
