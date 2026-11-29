import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { urlCursos, enlaceSeguro, pideCursos } from '../src/embed/placeta-cursos.js';
import { servidor } from '../scripts/serve.mjs';

test('componente: direccion de la API y enlaces seguros', () => {
  assert.equal(urlCursos('https://edu.example.org', { limit: '3' }), 'https://edu.example.org/pathways?audience=placeta_joven&limit=3');
  assert.ok(!urlCursos('https://edu.example.org', { limit: '999' }).includes('limit'));
  for (const v of ['javascript:alert(1)', 'https://malo.example.com/x', 'nada', undefined]) assert.equal(enlaceSeguro(v, 'https://edu.example.org'), null);
});
test('componente: consume la API real servida en local y los errores se propagan', async () => {
  const s = servidor({}); await new Promise((r) => s.listen(0, '127.0.0.1', r));
  const api = `http://127.0.0.1:${s.address().port}`;
  try {
    const cursos = await pideCursos(api, {});
    assert.equal(cursos.length, 3); assert.ok(cursos.every((c) => c.audience === 'placeta_joven' && enlaceSeguro(c.links.enroll, api)));
    const d = await (await fetch(`${api}/pathways/${cursos[0].slug}`)).json(); assert.equal(d.pathway.slug, cursos[0].slug);
    assert.equal((await fetch(`${api}/..%2fpackage.json`)).status, 404);
  } finally { s.close(); }
  await assert.rejects(pideCursos('https://x.example.org', {}, async () => new Response('no', { status: 500 })));
});
test('openapi: documenta los parametros que valida la API', () => {
  const o = JSON.parse(readFileSync(new URL('../src/openapi/pathways.json', import.meta.url)));
  assert.deepEqual(o.paths['/pathways'].get.parameters.map((p) => p.name), ['audience', 'modality', 'limit', 'offset']);
});
