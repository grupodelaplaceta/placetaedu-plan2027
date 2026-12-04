import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { deflateRawSync } from 'node:zlib';
import { corrige, ESPERADO } from '../api/_lib/lab/presupuesto.mjs';
import { evaluador } from '../api/_lib/lab/formulas.mjs';
import { desplaza, leeLibro } from '../api/_lib/lab/xlsx.mjs';
import { handle } from '../api/laboratorio.mjs';

const fx = (n) => readFileSync(new URL(`./fixtures/lab/${n}.xlsx`, import.meta.url));
const libro = (celdas) => ({ hojas: Object.entries(celdas).map(([nombre, c]) => ({ nombre, graficos: [], celdas: new Map(Object.entries(c).map(([ref, v]) => [ref, typeof v === 'string' && v.startsWith('=') ? { ref, formula: v.slice(1), valor: null } : { ref, formula: null, valor: v }])) })) });

test('el caso practico da 405 de ingresos, 290 de gastos, 115 de saldo y 71,60 %', () => {
  assert.equal(ESPERADO.ingresos, 405);
  assert.equal(ESPERADO.gastos, 290);
  assert.equal(ESPERADO.saldo, 115);
  assert.equal(Math.round(ESPERADO.porcentaje * 10000) / 100, 71.6);
});

test('la solucion completa saca 100 (hecha con openpyxl, sin valores guardados, y guardada con LibreOffice)', () => {
  for (const f of ['formulas', 'libreoffice']) {
    const r = corrige(fx(f));
    assert.equal(r.nota, 100, f);
    assert.equal(r.nivel, 'excelente');
    assert.equal(r.criterios.reduce((s, c) => s + c.max, 0), 100, 'la rubrica suma 100');
    assert.ok(r.control, 'se ha podido aplicar el escenario de control');
  }
});

test('las cifras escritas a mano no puntuan en calculos', () => {
  const r = corrige(fx('manual')), p = Object.fromEntries(r.criterios.map((c) => [c.id, c.puntos]));
  for (const k of ['importes', 'total_ingresos', 'total_gastos', 'saldo', 'porcentaje', 'si']) assert.equal(p[k], 0, k);
  assert.equal(r.superado, false);
});

test('formulas que no dependen de los datos (o sin SUMA) se detectan', () => {
  const r = corrige(fx('mitad')), p = Object.fromEntries(r.criterios.map((c) => [c.id, c]));
  assert.equal(p.total_ingresos.puntos, 5);
  assert.match(p.total_ingresos.detalle, /no usa la función/);
  assert.equal(p.total_gastos.puntos, 0);
  assert.equal(p.saldo.puntos, 0);
  assert.match(p.saldo.detalle, /no se actualiza/);
});

test('la plantilla vacia solo puntua las hojas', () => {
  const r = corrige(readFileSync(new URL('../src/descargas/LAB-EXC-01_plantilla.xlsx', import.meta.url)));
  assert.equal(r.nota, 10);
});

test('evaluador: operadores, porcentajes, SUM, IF, referencias entre hojas y ciclos', () => {
  const l = libro({ Datos: { A1: 30, A2: 6, A3: '=A1*A2', A4: '=SUM(A1:A3)', A5: '=IF(A4>=0,"Superávit","Déficit")', A6: '=200*21%', A7: '=A8', A8: '=A7', A9: '=ROUND(2/3,2)' }, 'Mi hoja': { B1: "='Datos'!A3+Datos!A1" } });
  const ev = evaluador(l);
  assert.equal(ev.valor('Datos', 'A3'), 180);
  assert.equal(ev.valor('Datos', 'A4'), 216);
  assert.equal(ev.valor('Datos', 'A5'), 'Superávit');
  assert.equal(ev.valor('Datos', 'A6'), 42);
  assert.deepEqual(ev.valor('Datos', 'A7'), { error: '#CIRC!' });
  assert.equal(ev.valor('Datos', 'A9'), 0.67);
  assert.equal(ev.valor('Mi hoja', 'B1'), 210);
  const cambiado = evaluador(l, new Map([['datos!A1', -1000]]));
  assert.equal(cambiado.valor('Datos', 'A5'), 'Déficit');
});

test('formulas compartidas: desplaza solo referencias relativas', () => {
  assert.equal(desplaza('B2*C2', 3, 0), 'B5*C5');
  assert.equal(desplaza('$B$2*C2+Datos!A1', 1, 1), '$B$2*D3+Datos!B2');
  assert.equal(desplaza('IF(A1>0,"B2","x")', 1, 0), 'IF(A2>0,"B2","x")');
});

// ZIP minimo para probar archivos malformados
function zip(archivos) {
  const loc = [], cen = []; let off = 0;
  for (const [nombre, texto] of Object.entries(archivos)) {
    const datos = Buffer.from(texto), comp = deflateRawSync(datos), n = Buffer.from(nombre);
    const h = Buffer.alloc(30); h.writeUInt32LE(0x04034b50, 0); h.writeUInt16LE(8, 8); h.writeUInt32LE(comp.length, 18); h.writeUInt32LE(datos.length, 22); h.writeUInt16LE(n.length, 26);
    loc.push(h, n, comp);
    const c = Buffer.alloc(46); c.writeUInt32LE(0x02014b50, 0); c.writeUInt16LE(8, 10); c.writeUInt32LE(comp.length, 20); c.writeUInt32LE(datos.length, 24); c.writeUInt16LE(n.length, 28); c.writeUInt32LE(off, 42);
    cen.push(c, n); off += 30 + n.length + comp.length;
  }
  const cd = Buffer.concat(cen), e = Buffer.alloc(22);
  e.writeUInt32LE(0x06054b50, 0); e.writeUInt16LE(Object.keys(archivos).length, 8); e.writeUInt16LE(Object.keys(archivos).length, 10); e.writeUInt32LE(cd.length, 12); e.writeUInt32LE(off, 16);
  return Buffer.concat([...loc, cd, e]);
}

test('archivos que no son libros o que intentan agotar memoria se rechazan con un codigo claro', () => {
  const codigo = (b) => { try { leeLibro(b); return 'ok'; } catch (e) { return e.codigo; } };
  assert.equal(codigo(Buffer.from('hola')), 'no_es_xlsx');
  assert.equal(codigo(zip({ 'a.txt': 'x' })), 'no_es_xlsx');
  assert.equal(codigo(zip({ 'xl/workbook.xml': 'x'.repeat(25 * 1024 * 1024) })), 'archivo_grande');
  assert.equal(codigo(Buffer.alloc(3 * 1024 * 1024)), 'archivo_grande');
  const muchas = `<worksheet><sheetData>${Array.from({ length: 20001 }, (_, i) => `<c r="A${i + 1}"><v>1</v></c>`).join('')}</sheetData></worksheet>`;
  assert.equal(codigo(zip({ 'xl/workbook.xml': '<sheets><sheet name="A" r:id="rId1"/></sheets>', 'xl/_rels/workbook.xml.rels': '<Relationship Id="rId1" Target="worksheets/sheet1.xml"/>', 'xl/worksheets/sheet1.xml': muchas })), 'demasiadas_celdas');
});

// API con Supabase simulado
const SITE = 'https://edu.example.org', AID = '11111111-1111-4111-8111-111111111111';
const ENV = { PUBLIC_SITE_URL: SITE, PUBLIC_SUPABASE_URL: 'https://db.example.org', SUPABASE_SERVICE_ROLE_KEY: 'sb_secret_ficticia', GOOGLE_CLIENT_ID: 'g', GOOGLE_CLIENT_SECRET: 's', SUPABASE_JWT_SECRET: 'x'.repeat(40) };
const COOKIE = `__Host-pe_sesion=${'a'.repeat(43)}`;
const pide = (cuerpo, h = {}, q = `?actividad=${AID}`) => new Request(`${SITE}/api/laboratorio${q}`, { method: 'POST', headers: { cookie: COOKIE, origin: SITE, ...h }, body: cuerpo, duplex: 'half' });
function banco(contexto = 'LAB-EXC-01', fallo = null) {
  const llamadas = [];
  const fetchImpl = async (url, init) => {
    const nombre = url.split('/rpc/')[1], args = JSON.parse(init.body);
    llamadas.push({ nombre, args });
    if (fallo && nombre === fallo.rpc) return new Response(JSON.stringify({ code: fallo.code, message: fallo.message }), { status: 400 });
    if (nombre === 'lab_xlsx_contexto') return new Response(JSON.stringify(contexto));
    if (nombre === 'lab_xlsx_registra') return new Response(JSON.stringify({ score: args.nota, minimum: 50, passed: args.nota >= 50, copia: false }));
    return new Response('null');
  };
  return { fetchImpl, llamadas };
}

test('API: corrige, guarda la nota con la huella del archivo y devuelve la rubrica', async (t) => {
  const b = banco();
  const r = await handle(pide(fx('formulas')), ENV, b.fetchImpl);
  if (r.status === 503) return t.skip('configuracion de firma distinta en este entorno');
  assert.equal(r.status, 200);
  const d = await r.json();
  assert.equal(d.nota, 100);
  assert.equal(d.guardado.passed, true);
  const reg = b.llamadas.find((x) => x.nombre === 'lab_xlsx_registra');
  assert.match(reg.args.sha, /^[0-9a-f]{64}$/);
  assert.equal(reg.args.detalle.length, 11);
  assert.equal(reg.args.hash.length, 64);
});

test('API: sin sesion, otro origen, actividad no valida, archivo roto o sin matricula', async (t) => {
  const b = banco();
  const r0 = await handle(pide(fx('formulas')), ENV, b.fetchImpl);
  if (r0.status === 503) return t.skip('configuracion de firma distinta en este entorno');
  assert.equal((await handle(pide(fx('formulas'), { cookie: '' }), ENV, b.fetchImpl)).status, 401);
  assert.equal((await handle(pide(fx('formulas'), { origin: 'https://malo.example.org' }), ENV, b.fetchImpl)).status, 403);
  assert.equal((await handle(pide(fx('formulas'), {}, '?actividad=x'), ENV, b.fetchImpl)).status, 400);
  const roto = await handle(pide(Buffer.from('no es un excel')), ENV, b.fetchImpl);
  assert.equal(roto.status, 422);
  assert.match((await roto.json()).mensaje, /Libro de Excel/);
  const sin = banco('LAB-EXC-01', { rpc: 'lab_xlsx_contexto', code: '42501', message: 'No estas matriculado' });
  assert.equal((await handle(pide(fx('formulas')), ENV, sin.fetchImpl)).status, 403);
  assert.ok(!sin.llamadas.some((x) => x.nombre === 'lab_xlsx_registra'));
  const tope = banco('LAB-EXC-01', { rpc: 'lab_xlsx_contexto', code: 'P0001', message: 'Has llegado a las 20 entregas de hoy.' });
  const r = await handle(pide(fx('formulas')), ENV, tope.fetchImpl);
  assert.equal(r.status, 429);
  assert.match((await r.json()).mensaje, /20 entregas/);
  assert.equal((await handle(new Request(`${SITE}/api/laboratorio`, { method: 'GET' }), ENV, b.fetchImpl)).status, 405);
});
