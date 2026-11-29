import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { ruta, progreso, siguiente, resumenNota } from '../src/js/campus-core.js';
import { contenidosSql, leeContenidos } from '../scripts/gen-contenidos.mjs';

const lee = (f) => readFileSync(new URL('../' + f, import.meta.url), 'utf8');
test('campus: rutas validadas', () => {
  const id = '10000000-0000-0000-0000-000000000001';
  assert.deepEqual(ruta('#curso/' + id), { vista: 'curso', curso: id, actividad: null });
  for (const h of ['', '#curso/x', '#__proto__', '#constructor']) assert.equal(ruta(h).vista, 'inicio');
});
test('campus: progreso, siguiente unidad y nota', () => {
  const a = [{ id: 1 }, { id: 2 }, { id: 3, required: false }];
  assert.deepEqual(progreso(a, new Set([1, 3])), { hechas: 1, total: 2, pct: 50 });
  assert.equal(siguiente(a, new Set([1])).id, 2); assert.equal(siguiente([], new Set()), null);
  assert.match(resumenNota({ graded_weight: 0, passing_grade: 50 }), /Todavía no/);
  assert.match(resumenNota({ graded_weight: 50, average: 75.5, passing_grade: 50, complete: false, passed: false }), /provisional: 75,5/);
});
test('contenidos: la semilla esta al dia y las respuestas no se publican', () => {
  const sql = contenidosSql(JSON.parse(lee('src/data/courses.json')), leeContenidos());
  assert.equal(lee('supabase/seed-contenidos.sql'), sql, 'ejecuta node scripts/gen-contenidos.mjs');
  assert.ok(!readdirSync(new URL('../src/data', import.meta.url)).includes('contenidos'));
});
