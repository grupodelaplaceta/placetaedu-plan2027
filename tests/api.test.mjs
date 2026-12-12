import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync, readdirSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from '../scripts/build.mjs';
import { modelo, ACCESO } from '../scripts/api.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const DIST = join(ROOT, 'dist');
build();
const leer = (f) => JSON.parse(readFileSync(join(DIST, 'api/v1', f), 'utf8'));
const courses = JSON.parse(readFileSync(join(ROOT, 'src/data/courses.json'), 'utf8'));
const programas = JSON.parse(readFileSync(join(ROOT, 'src/data/programas.json'), 'utf8'));
const CAMPOS = ['id', 'titulo', 'resumen', 'horas', 'destacado', 'programa', 'acceso', 'portada', 'enlace'];

test('el catalogo publico tiene todos los cursos con solo los campos documentados', () => {
  const cat = leer('cursos.json');
  assert.equal(cat.total, courses.length);
  assert.equal(cat.cursos.length, courses.length);
  for (const c of cat.cursos) assert.deepEqual(Object.keys(c), CAMPOS, c.id);
});

test('cada curso tiene una modalidad valida y los totales cuadran', () => {
  const cat = leer('cursos.json');
  const ids = programas.map((p) => p.id);
  assert.deepEqual(ids, ['placeta-joven', 'administracion']);
  for (const c of cat.cursos) assert.ok(ids.includes(c.programa.id), c.id);
  for (const p of cat.programas) assert.equal(p.total, cat.cursos.filter((c) => c.programa.id === p.id).length);
  for (const p of ids) assert.equal(leer(`programas/${p}.json`).cursos.every((c) => c.programa.id === p), true);
});

test('un programa desconocido o un acceso desconocido rompen el build', () => {
  assert.throws(() => modelo([{ ...courses[0], programa: 'x' }], programas), /programa desconocido/);
  assert.throws(() => modelo([{ ...courses[0], modality: 'x' }], programas), /acceso desconocido/);
});

test('cada curso tiene su portada SVG con la roseta original y sin scripts ni recursos externos', () => {
  for (const c of leer('cursos.json').cursos) {
    const f = join(DIST, c.portada.url);
    assert.ok(existsSync(f), c.id);
    const svg = readFileSync(f, 'utf8');
    assert.match(svg, /^<svg xmlns="http:\/\/www\.w3\.org\/2000\/svg"/);
    assert.ok(!/<script|onload=|href="https?:|xlink:href="https?:/i.test(svg), c.id);
    assert.ok(svg.includes(readFileSync(join(ROOT, 'src/img/rosette-edu.png')).toString('base64')), `${c.id}: roseta modificada`);
    assert.ok(existsSync(join(DIST, 'api/v1/cursos', `${c.id}.json`)));
  }
});

test('la API no expone nada personal ni interno', () => {
  const todo = [leer('cursos.json'), leer('openapi.json')].map((o) => JSON.stringify(o)).join('');
  assert.ok(!/@|DIP-|service_role|supabase|password|token/i.test(todo));
});

test('la especificacion OpenAPI es coherente con los ficheros generados', () => {
  const o = leer('openapi.json');
  assert.equal(o.openapi, '3.1.0');
  assert.deepEqual(Object.keys(o.components.schemas.Curso.properties), CAMPOS);
  assert.deepEqual(o.components.schemas.Curso.properties.acceso.properties.id.enum, Object.keys(ACCESO));
});

test('las cabeceras de la API: solo lectura, CORS abierto solo para GET y cache de CDN', () => {
  const v = JSON.parse(readFileSync(join(ROOT, 'vercel.json'), 'utf8'));
  for (const src of ['/api/v1/(.*)', '/js/placeta-cursos.js']) {
    const h = Object.fromEntries(v.headers.find((x) => x.source === src).headers.map((x) => [x.key, x.value]));
    assert.equal(h['Access-Control-Allow-Origin'], '*');
    assert.equal(h['Access-Control-Allow-Methods'], 'GET, HEAD, OPTIONS');
    assert.ok(!('Access-Control-Allow-Credentials' in h));
    assert.match(h['Cache-Control'], /public/);
  }
  assert.match(readFileSync(join(ROOT, 'src/_headers'), 'utf8'), /\/api\/v1\/\*\n {2}Access-Control-Allow-Origin: \*/);
});

test('el componente incrustable llega al build y no usa APIs peligrosas', () => {
  const js = readFileSync(join(DIST, 'js/placeta-cursos.js'), 'utf8');
  assert.match(js, /customElements\.define\('placeta-cursos'/);
  assert.ok(!/innerHTML|insertAdjacentHTML|eval\(|document\.write/.test(js));
});
