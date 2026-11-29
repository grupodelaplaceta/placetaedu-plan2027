import { test } from 'node:test';
import assert from 'node:assert/strict';
import { verifica, normaliza } from '../src/js/verificar-core.js';

const fila = { valid: true, holder_name: 'Persona Ficticia', course_title: 'Curso', issued_at: '2026-11-22T10:00:00Z' };
test('verificacion: normaliza el codigo y devuelve solo lo imprescindible', async () => {
  assert.equal(normaliza(' pedu-2026-0a7f3c '), 'PEDU-2026-0A7F3C');
  const r = await verifica('pedu-2026-0a7f3c', async (c) => { assert.equal(c, 'PEDU-2026-0A7F3C'); return [fila]; });
  assert.deepEqual(r, { estado: 'valido', titular: 'Persona Ficticia', curso: 'Curso', fecha: '2026-11-22' });
});
test('verificacion: formato erroneo no llega al servidor', async () => {
  for (const c of ['', 'hola', "PEDU-2026-0A7F3C' or 1=1", 'PEDU-2026-ZZZZZZ']) assert.equal((await verifica(c, () => assert.fail('no debe buscar'))).estado, 'formato');
});
test('verificacion: inexistente, revocado y fallo del servicio', async () => {
  const c = 'PEDU-2026-000000';
  assert.equal((await verifica(c, async () => [])).estado, 'inexistente');
  assert.equal((await verifica(c, async () => [{ ...fila, valid: false }])).estado, 'revocado');
  assert.equal((await verifica(c, async () => { throw new Error('red'); })).estado, 'error');
  assert.equal((await verifica(c, async () => ({}))).estado, 'error');
});
