import { test } from 'node:test';
import assert from 'node:assert/strict';
import { handle } from '../api/pathways.mjs';

const get = (path, headers = {}, env = {}) => handle(new Request('https://edu.example.org' + path, { headers }), { PUBLIC_SITE_URL: 'https://edu.example.org', ...env });

test('por defecto devuelve solo los cursos exclusivos de Placeta Joven', async () => {
  const r = await get('/pathways'); assert.equal(r.status, 200);
  const j = await r.json();
  assert.equal(j.version, 1); assert.equal(j.audience, 'placeta_joven'); assert.ok(j.total >= 3);
  assert.ok(j.pathways.every((p) => p.audience === 'placeta_joven'));
  assert.equal(r.headers.get('content-type'), 'application/json; charset=utf-8');
  assert.match(r.headers.get('cache-control'), /s-maxage=300/);
});
test('cada curso trae portada, enlaces y temario, y ningun dato personal', async () => {
  const j = await (await get('/pathways')).json(); const p = j.pathways[0];
  assert.match(p.cover.url, /^https:\/\/edu\.example\.org\/covers\/[a-z0-9-]+\.svg$/);
  assert.match(p.links.enroll, /programa=placeta_joven&curso=/);
  assert.ok(p.syllabus.length > 0 && p.units > 0 && p.objectives.length > 0);
  assert.ok(!/@|DIP-/.test(JSON.stringify(j)));
});
test('el catalogo publico es otro conjunto y no se mezcla', async () => {
  const pub = await (await get('/pathways?audience=public')).json(); const ex = await (await get('/pathways')).json();
  assert.ok(pub.pathways.length >= 8);
  const slugs = new Set(pub.pathways.map((p) => p.slug));
  assert.ok(ex.pathways.every((p) => !slugs.has(p.slug)));
});
test('detalle por slug, 404 y validacion de entradas', async () => {
  const ex = await (await get('/pathways')).json(); const s = ex.pathways[0].slug;
  const d = await (await get('/pathways?slug=' + s)).json(); assert.equal(d.pathway.slug, s);
  assert.equal((await get('/pathways?slug=no-existe-este-curso')).status, 404);
  for (const q of ['?slug=../etc/passwd', '?slug=A_B', '?audience=otro', '?modality=x', '?limit=0', '?limit=101', '?offset=-1', '?limit=abc']) assert.equal((await get('/pathways' + q)).status, 400, q);
});
test('filtros y paginacion', async () => {
  const j = await (await get('/pathways?limit=1&offset=1')).json(); assert.equal(j.count, 1); assert.equal(j.pathways.length, 1);
  const m = await (await get('/pathways?modality=cisco')).json(); assert.equal(m.total, 0);
});
test('ETag y respuesta 304', async () => {
  const a = await get('/pathways'); const etag = a.headers.get('etag'); assert.ok(etag);
  assert.equal((await get('/pathways', { 'if-none-match': etag })).status, 304);
});
test('CORS: solo los origenes permitidos', async () => {
  const env = { ALLOWED_ORIGINS: 'https://joven.example.org, https://otro.example.org' };
  const ok = await get('/pathways', { origin: 'https://joven.example.org' }, env); assert.equal(ok.headers.get('access-control-allow-origin'), 'https://joven.example.org');
  const no = await get('/pathways', { origin: 'https://malo.example.com' }, env); assert.equal(no.headers.get('access-control-allow-origin'), null);
  assert.equal(ok.headers.get('vary'), 'Origin');
  const pre = await handle(new Request('https://edu.example.org/pathways', { method: 'OPTIONS', headers: { origin: 'https://joven.example.org' } }), env); assert.equal(pre.status, 204);
});
test('clave de API opcional: si esta definida, se exige', async () => {
  const env = { PLACETAJOVEN_API_KEY: 'clave-de-prueba-123' };
  assert.equal((await get('/pathways', {}, env)).status, 401);
  assert.equal((await get('/pathways', { authorization: 'Bearer incorrecta' }, env)).status, 401);
  assert.equal((await get('/pathways', { authorization: 'Bearer clave-de-prueba-123' }, env)).status, 200);
});
test('solo GET y OPTIONS', async () => {
  const r = await handle(new Request('https://edu.example.org/pathways', { method: 'POST', body: '{}' }), {}); assert.equal(r.status, 405);
});
test('con Supabase configurado usa la RPC de solo lectura y, si falla, cae a los datos incluidos', async () => {
  const llamadas = []; const orig = globalThis.fetch;
  globalThis.fetch = async (u, init) => { llamadas.push([u, init]); return new Response(JSON.stringify([{ slug: 'curso-db', title: 'Curso DB', summary: 's', modality: 'open', hours: 5, audience: 'placeta_joven', tone: 'a', glyph: 'doc', objectives: [], syllabus: [{ title: 'M', units: [{ title: 'U', kind: 'Teoría' }] }], passing_grade: 55 }]), { status: 200 }); };
  try {
    const env = { PUBLIC_SUPABASE_URL: 'https://abc.supabase.co', PUBLIC_SUPABASE_ANON_KEY: 'anon-demo' };
    const j = await (await get('/pathways', {}, env)).json();
    assert.equal(j.source, 'supabase'); assert.equal(j.pathways[0].slug, 'curso-db'); assert.equal(j.pathways[0].passing_grade, 55);
    assert.equal(llamadas[0][0], 'https://abc.supabase.co/rest/v1/rpc/pathways_public'); assert.equal(llamadas[0][1].method, 'POST');
    globalThis.fetch = async () => { throw new Error('caido'); };
    assert.equal((await (await get('/pathways', {}, env)).json()).source, 'static');
  } finally { globalThis.fetch = orig; }
});
