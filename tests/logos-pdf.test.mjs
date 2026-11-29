import { test } from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { certificadoPdf, decodePng, cargaImagen, fechaLarga } from '../scripts/pdf.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const fx = (n) => readFileSync(join(ROOT, 'tests/fixtures', n));
const sb = { module: { exports: {} } }; vm.runInNewContext(readFileSync(join(ROOT, 'src/js/logos.js'), 'utf8'), sb); const L = sb.module.exports;
const u8 = (b) => new Uint8Array(b);

/* ---------- Validacion de logos ---------- */
test('logos: PNG y JPEG validos', () => {
  const p = L.validar(u8(fx('logo-ok.png')), 'image/png'); assert.deepEqual([p.ok, p.tipo, p.ancho, p.alto], [true, 'image/png', 200, 100]);
  const j = L.validar(u8(fx('logo-ok.jpg')), 'image/jpeg'); assert.deepEqual([j.ok, j.tipo, j.ancho, j.alto], [true, 'image/jpeg', 240, 120]);
});
test('logos: rechaza lo que no es una imagen PNG/JPEG aunque lleve extension de imagen (SVG con script)', () => {
  const r = L.validar(u8(fx('falso.png')), 'image/png'); assert.equal(r.ok, false); assert.match(r.error, /Formato no válido/);
  assert.equal(L.validar(u8(Buffer.from('GIF89a......')), 'image/gif').ok, false);
});
test('logos: tipo declarado distinto del real, tamano, dimensiones, proporcion y CMYK', () => {
  assert.match(L.validar(u8(fx('logo-ok.png')), 'image/jpeg').error, /no coincide/);
  assert.match(L.validar(u8(fx('logo-ok.png')), 'image/png', 1048577).error, /más de 1 MB/); assert.equal(L.validar(u8(fx('logo-ok.png')), 'image/png', 1048576).ok, true);
  assert.match(L.validar(u8(fx('logo-pequeno.png')), 'image/png').error, /demasiado pequeño/);
  assert.match(L.validar(u8(fx('logo-alargado.png')), 'image/png').error, /alargado/);
  assert.match(L.validar(u8(fx('logo-cmyk.jpg')), 'image/jpeg').error, /CMYK/);
  assert.match(L.validar(u8(Buffer.alloc(0)), 'image/png').error, /vacío/);
});

/* ---------- Imagenes en el PDF ---------- */
test('PDF: decodifica PNG con transparencia sobre blanco y rechaza formatos no admitidos', () => {
  const a = decodePng(fx('logo-ok.png')); assert.deepEqual([a.w, a.h], [200, 100]); assert.deepEqual([...a.rgb.slice(0, 3)], [0, 166, 214]);
  assert.equal(cargaImagen(fx('logo-ok.jpg')).dict.includes('DCTDecode'), true);
  assert.throws(() => cargaImagen(fx('logo-cmyk.jpg')), /CMYK/); assert.throws(() => cargaImagen(fx('falso.png')), /no soportado/);
});

/* ---------- Certificado ---------- */
const BASE = { nombre: 'Marta Puig Serra', curso: 'Competencia digital para el empleo', horas: 20, fecha: '2026-11-09', codigo: 'PEDU-2026-11CC90', nota: 79, minimo: 50, modalidad: 'Curso por convenio', fontDir: '/inexistente' };
const txt = (o) => certificadoPdf({ ...BASE, ...o }).toString('latin1');
const imagenes = (s) => (s.match(/\/Subtype \/Image/g) || []).length;

test('certificado: lo de Cisco solo cuando aplica (texto y logo)', () => {
  const no = txt({}), si = txt({ cisco: true, modalidad: 'Curso Cisco Networking Academy', curso: 'Fundamentos de redes' });
  assert.ok(!/Cisco/.test(no), 'un curso no Cisco no lleva nada de Cisco'); assert.match(si, /Curso preparado con Cisco Networking Academy/);
  assert.equal(imagenes(si) - imagenes(no), 0 + 0 + 0 + 1 - 0 - 0 + 0, 'el logo de Cisco solo aparece en cursos Cisco');
});
test('certificado: firma del presidente y cargo; sin firma en las muestras publicas', () => {
  const con = txt({}), sin = txt({ firma: false });
  for (const s of [con, sin]) { assert.match(s, /Mikel Alegre Marcos/); assert.match(s, /Presidente de Grupo de La Placeta/); assert.ok(!/La Direcci.n del Departamento/.test(s)); }
  assert.equal(imagenes(con) - imagenes(sin), 1, 'la firma es una imagen mas');
});
test('certificado real: sin texto de muestra; la muestra lo lleva', () => {
  assert.ok(!/MUESTRA/.test(txt({}))); assert.match(txt({ muestra: true }), /MUESTRA SIN VALIDEZ/);
});
test('certificado: entidad del convenio con aviso y logo', () => {
  const e = txt({ entidad: { nombre: 'Escola Nova', logo: fx('logo-ok.png') } }), n = txt({});
  assert.match(e, /Realizado en colaboraci.n con Escola Nova/); assert.ok(!/colaboraci.n con/.test(n)); assert.equal(imagenes(e) - imagenes(n), 1);
  const sinLogo = txt({ entidad: { nombre: 'Escola Nova', logo: null } }); assert.match(sinLogo, /Escola Nova/); assert.equal(imagenes(sinLogo), imagenes(n));
  assert.throws(() => txt({ entidad: { nombre: 'X', logo: Buffer.from('no es imagen') } }), /no soportado/);
});
test('certificado: nota con coma, modalidad, horas y fecha en espanol; nombres largos no desbordan', () => {
  const s = txt({ nota: 79.5 }); assert.match(s, /calificaci.n final: 79,5 sobre 100 \\\(nota m.nima: 50\\\)/);  // los parentesis van escapados en el PDF assert.match(s, /Curso por convenio/); assert.match(s, /20 horas/);
  assert.equal(fechaLarga('2026-11-09'), '9 de noviembre de 2026');
  const largo = certificadoPdf({ ...BASE, nombre: 'María José Ñúñez-García de la Torre y Fernández-Villanueva de los Ríos', curso: 'Curso con un título larguísimo '.repeat(6) });
  assert.equal(largo.subarray(0, 5).toString(), '%PDF-');
});
test('las muestras publicas no incluyen la firma y los recursos privados no se publican', () => {
  const dist = join(ROOT, 'dist');
  assert.ok(!existsSync(join(dist, 'assets')) && !existsSync(join(dist, 'firma.png')), 'assets/ no se copia a dist');
  const s = readFileSync(join(dist, 'ejemplo/certificado-PEDU-2026-1D44A8.pdf')).toString('latin1');
  assert.equal(imagenes(s), 3, 'logo, sello y Cisco; sin firma');
  const e = readFileSync(join(dist, 'ejemplo/certificado-PEDU-2026-11CC90.pdf')).toString('latin1');
  assert.equal(imagenes(e), 3, 'logo, sello y logo de la entidad; sin Cisco ni firma'); assert.ok(!/Cisco/.test(e));
});
