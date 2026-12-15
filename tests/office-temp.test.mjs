import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { crearServicio, baseUpn, passwordTemporal } from '../server/office-temp/servicio.mjs';
import { crearGraph, GraphError } from '../server/office-temp/graph.mjs';
import { leerConfig } from '../server/office-temp/config.mjs';
import { dotacionOfficePdf } from '../scripts/pdf.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const SKU = { skuId: 'sku-1', skuPartNumber: 'O365_BUSINESS_ESSENTIALS', servicePlans: [
  { servicePlanId: 'p-exo', servicePlanName: 'EXCHANGE_S_STANDARD' }, { servicePlanId: 'p-spo', servicePlanName: 'SHAREPOINTSTANDARD' }, { servicePlanId: 'p-wac', servicePlanName: 'SHAREPOINTWAC' }, { servicePlanId: 'p-teams', servicePlanName: 'TEAMS1' }] };
const CONFIG = { dominio: 'edu.laplaceta.org', sku: 'O365_BUSINESS_ESSENTIALS', planesDeshabilitados: ['EXCHANGE_S_STANDARD', 'TEAMS1'], usageLocation: 'ES' };

// Dobles en memoria de la base de datos y de Microsoft Graph
function escenario({ libres = 5, curso = {}, alumno = {}, matricula = {}, fallos = {} } = {}) {
  const filas = [], usuarios = new Map(), llamadas = [], correos = [];
  const m = { id: 'e1', usuario_id: 'u1', curso_id: 'c1', estado: 'active', curso: { titulo: 'Excel desde cero', requiere_office_temp: true, ends_at: '2027-03-31T00:00:00Z', ...curso }, ...matricula };
  const repo = {
    matricula: async (id) => (id === m.id ? m : id === 'e2' ? { ...m, id: 'e2', curso_id: 'c2' } : null),
    alumno: async () => ({ email: 'marta@example.org', email_verificado: true, nombre: 'Marta Puig Serra', ...alumno }),
    vigente: async (u) => filas.find((f) => f.usuario_id === u && ['pendiente', 'activa', 'error'].includes(f.estado)) || null,
    crear: async (f) => {
      if (filas.some((x) => x.usuario_id === f.usuario_id && ['pendiente', 'activa', 'error'].includes(x.estado))) throw Object.assign(new Error('409'), { conflicto: true });
      const r = { id: 'd' + (filas.length + 1), microsoft_user_id: null, pdf_generado: false, correo_enviado: false, intentos: 0, ...f }; filas.push(r); return { ...r };
    },
    actualizar: async (id, c) => { const f = filas.find((x) => x.id === id); Object.assign(f, c); return { ...f }; },
    upnUsado: async (upn) => filas.some((f) => f.upn_microsoft === upn),
    paraBaja: async () => filas.filter((f) => f.estado === 'activa').map((d) => ({ dotacion: { ...d }, motivo: 'curso_finalizado' })),
    altasPendientes: async () => filas.filter((f) => f.estado === 'error' || (f.estado === 'activa' && !f.correo_enviado)).map((f) => ({ ...f }))
  };
  const graph = {
    licencias: async () => [{ ...SKU, libres }],
    buscarUsuario: async (k) => [...usuarios.values()].find((u) => u.id === k || u.userPrincipalName === k) || null,
    crearUsuario: async (u) => { llamadas.push(['crear', u]); if (fallos.crear) throw new GraphError(503, 'x', 'caido'); const r = { id: 'ms-' + (usuarios.size + 1), userPrincipalName: u.upn }; usuarios.set(r.id, r); return r; },
    cambiarPassword: async (id) => llamadas.push(['password', id]),
    asignarLicencia: async (id, sku, planes) => { llamadas.push(['licencia', id, sku, planes]); if (fallos.licencia) { fallos.licencia--; throw new GraphError(429, 'TooMany', 'lento'); } },
    quitarLicencia: async (id, sku) => llamadas.push(['quitar', id, sku]),
    borrarUsuario: async (id) => { llamadas.push(['borrar', id]); usuarios.delete(id); },
    purgarUsuario: async (id) => llamadas.push(['purgar', id])
  };
  const correo = async (c) => { if (fallos.correo) { fallos.correo--; throw new Error('smtp'); } correos.push(c); };
  const svc = crearServicio({ repo, graph, pdf: dotacionOfficePdf, correo, config: CONFIG, ahora: () => new Date('2026-12-15T10:00:00Z') });
  return { svc, filas, usuarios, llamadas, correos };
}

test('office: nombre de cuenta nombre.apellido en ASCII', () => {
  assert.equal(baseUpn('Íñigo de la Peña'), 'inigo.pena');
  assert.equal(baseUpn('Marta Puig Serra'), 'marta.serra');
  assert.equal(baseUpn('  '), 'alumno');
  assert.equal(baseUpn("O'Brien"), 'obrien');
});

test('office: contrasena temporal larga y con los cuatro tipos de caracter', () => {
  const vistas = new Set();
  for (let i = 0; i < 50; i++) {
    const p = passwordTemporal();
    assert.equal(p.length, 16);
    for (const re of [/[A-Z]/, /[a-z]/, /[0-9]/, /[^A-Za-z0-9]/]) assert.match(p, re);
    vistas.add(p);
  }
  assert.equal(vistas.size, 50);
});

test('office: alta completa crea usuario, asigna licencia sin correo, genera PDF y envia correo', async () => {
  const { svc, filas, llamadas, correos } = escenario();
  const r = await svc.alta('e1');
  assert.equal(r.resultado, 'activa');
  assert.equal(r.upn, 'marta.serra@edu.laplaceta.org');
  const crear = llamadas.find((l) => l[0] === 'crear')[1];
  assert.equal(crear.usageLocation, 'ES');
  assert.deepEqual(llamadas.find((l) => l[0] === 'licencia').slice(2), ['sku-1', ['p-exo', 'p-teams']]);
  assert.equal(correos.length, 1);
  assert.equal(correos[0].para, 'marta@example.org');
  assert.ok(correos[0].texto.includes(crear.password));
  assert.match(correos[0].texto, /Descarga en tu equipo/);
  assert.ok(correos[0].adjuntos[0].contenido.toString('latin1').startsWith('%PDF-1.4'));
  const f = filas[0];
  assert.deepEqual([f.estado, f.pdf_generado, f.correo_enviado, f.microsoft_user_id], ['activa', true, true, 'ms-1']);
  assert.ok(!JSON.stringify(filas).includes(crear.password), 'la contrasena no se guarda');
});

test('office: no aplica a cursos sin requiere_office_temp ni a alumnos sin validar', async () => {
  assert.equal((await escenario({ curso: { requiere_office_temp: false } }).svc.alta('e1')).resultado, 'no_aplica');
  assert.equal((await escenario({ alumno: { email_verificado: false } }).svc.alta('e1')).resultado, 'alumno_no_validado');
  assert.equal((await escenario({ matricula: { estado: 'pending_payment' } }).svc.alta('e1')).resultado, 'matricula_no_activa');
  assert.equal((await escenario({ curso: { ends_at: '2026-12-01T00:00:00Z' } }).svc.alta('e1')).resultado, 'curso_cerrado');
});

test('office: sin licencias libres no se crea nada', async () => {
  const { svc, filas, llamadas } = escenario({ libres: 0 });
  assert.equal((await svc.alta('e1')).resultado, 'sin_licencias');
  assert.equal(filas.length, 0);
  assert.equal(llamadas.length, 0);
});

test('office: una sola dotacion vigente por alumno y alta idempotente', async () => {
  const { svc, llamadas, correos } = escenario();
  await svc.alta('e1');
  assert.equal((await svc.alta('e1')).resultado, 'ya_activa');
  assert.equal((await svc.alta('e2')).resultado, 'ya_tiene_dotacion');
  assert.equal(llamadas.filter((l) => l[0] === 'crear').length, 1);
  assert.equal(correos.length, 1);
});

test('office: nombre de cuenta ocupado en Microsoft -> sufijo numerico', async () => {
  const { svc, usuarios } = escenario();
  usuarios.set('otro', { id: 'otro', userPrincipalName: 'marta.serra@edu.laplaceta.org' });
  assert.equal((await svc.alta('e1')).upn, 'marta.serra2@edu.laplaceta.org');
});

test('office: fallo de correo deja la cuenta activa y el reintento envia uno solo con contrasena nueva', async () => {
  const { svc, filas, llamadas, correos } = escenario({ fallos: { correo: 1 } });
  assert.equal((await svc.alta('e1')).resultado, 'error');
  assert.deepEqual([filas[0].estado, filas[0].correo_enviado, filas[0].intentos], ['activa', false, 1]);
  assert.match(filas[0].ultimo_error, /smtp/);
  assert.equal((await svc.alta('e1')).resultado, 'activa');
  assert.equal(llamadas.filter((l) => l[0] === 'crear').length, 1);
  assert.equal(llamadas.filter((l) => l[0] === 'password').length, 1);
  assert.equal(correos.length, 1);
});

test('office: fallo de Graph al crear marca error y el barrido lo reintenta', async () => {
  const fallos = { crear: true };
  const { svc, filas } = escenario({ fallos });
  assert.equal((await svc.alta('e1')).resultado, 'error');
  assert.equal(filas[0].estado, 'error');
  fallos.crear = false;
  const r = await svc.barrido();
  assert.equal(r.altas, 1);
  assert.equal(filas[0].estado, 'activa');
});

test('office: baja quita licencia, borra y purga la cuenta y libera el hueco', async () => {
  const { svc, filas, llamadas, usuarios } = escenario();
  await svc.alta('e1');
  const r = await svc.baja({ usuarioId: 'u1', cursoId: 'c1', motivo: 'certificado_emitido' });
  assert.equal(r.resultado, 'borrada');
  assert.deepEqual(llamadas.slice(-3).map((l) => l[0]), ['quitar', 'borrar', 'purgar']);
  assert.equal(usuarios.size, 0);
  assert.deepEqual([filas[0].estado, filas[0].motivo_baja, filas[0].fecha_baja], ['borrada', 'certificado_emitido', '2026-12-15T10:00:00.000Z']);
  assert.equal((await svc.baja({ usuarioId: 'u1', cursoId: 'c1', motivo: 'certificado_emitido' })).resultado, 'sin_dotacion');
  assert.equal((await svc.alta('e2')).resultado, 'activa', 'tras la baja puede tener otra dotacion');
  await assert.rejects(svc.baja({ usuarioId: 'u1', cursoId: 'c1', motivo: 'otro' }));
});

test('office: nunca borra cuentas fuera del dominio de dotaciones', async () => {
  const { svc, filas, llamadas } = escenario();
  await svc.alta('e1');
  filas[0].upn_microsoft = 'direccion@laplaceta.org';
  await assert.rejects(svc.baja({ usuarioId: 'u1', cursoId: 'c1', motivo: 'baja_manual' }), /no pertenece/);
  assert.ok(!llamadas.some((l) => l[0] === 'borrar'));
});

test('office: barrido diario borra dotaciones de cursos cerrados', async () => {
  const { svc, filas } = escenario();
  await svc.alta('e1');
  const r = await svc.barrido();
  assert.equal(r.borradas, 1);
  assert.equal(filas[0].motivo_baja, 'curso_finalizado');
});

test('office: Graph reintenta 429 respetando Retry-After y no reintenta 400', async () => {
  const esperas = [], respuestas = [
    new Response(JSON.stringify({ access_token: 't', expires_in: 3600 }), { status: 200 }),
    new Response('{}', { status: 429, headers: { 'retry-after': '2' } }),
    new Response('{}', { status: 503 }),
    new Response(JSON.stringify({ id: 'ms-9' }), { status: 201 }),
    new Response(JSON.stringify({ error: { code: 'Request_BadRequest', message: 'mal' } }), { status: 400 }),
    new Response(JSON.stringify({ error: { code: 'Request_ResourceNotFound', message: 'no' } }), { status: 404 })
  ];
  const urls = [];
  const g = crearGraph({ tenantId: 'ten', clientId: 'id', clientSecret: 's', baseMs: 100, dormir: async (ms) => esperas.push(ms), fetch: async (u) => { urls.push(u); return respuestas.shift(); } });
  assert.deepEqual(await g.crearUsuario({ upn: 'a.b@edu.laplaceta.org', nombre: 'A B', password: 'x', usageLocation: 'ES' }), { id: 'ms-9' });
  assert.deepEqual(esperas, [2000, 200]);
  await assert.rejects(g.asignarLicencia('ms-9', 's', []), (e) => e instanceof GraphError && e.status === 400);
  assert.equal(await g.borrarUsuario('ms-9'), null, '404 al borrar = ya no existe');
  assert.match(urls[0], /login\.microsoftonline\.com\/ten\/oauth2\/v2\.0\/token/);
});

test('office: credencial rechazada al pedir el token falla al momento como invalid_client, sin reintentos', async () => {
  let llamadas = 0;
  const esperas = [];
  const g = crearGraph({ tenantId: 'ten', clientId: 'id', clientSecret: 'malo', dormir: async (ms) => esperas.push(ms),
    fetch: async () => { llamadas++; return new Response(JSON.stringify({ error: 'invalid_client' }), { status: 401 }); } });
  await assert.rejects(g.licencias(), (e) => e instanceof GraphError && e.status === 401 && e.code === 'invalid_client');
  assert.equal(llamadas, 1);
  assert.deepEqual(esperas, []);
});

test('office: configuracion exige variables y desactiva correo y Teams por defecto (OneDrive con cuota minima)', () => {
  assert.throws(() => leerConfig({}), /MS_TENANT_ID/);
  const c = leerConfig({ MS_TENANT_ID: 't', MS_CLIENT_ID: 'c', MS_CLIENT_SECRET: 's', OFFICE_TEMP_SKU: 'X', SUPABASE_URL: 'u', SUPABASE_SERVICE_ROLE_KEY: 'k' });
  assert.equal(c.servicio.dominio, 'edu.laplaceta.org');
  assert.deepEqual(c.servicio.planesDeshabilitados, ['EXCHANGE_S_STANDARD', 'TEAMS1']);
  assert.equal(c.servicio.purgar, true);
});

test('office: PDF de alta valido con aviso de borrado', () => {
  const b = dotacionOfficePdf({ nombre: 'Marta Puig Serra', curso: 'Excel desde cero', upn: 'marta.serra@edu.laplaceta.org', password: 'Ab3#kP9q-Xm2=Rt7', fecha: '2026-12-15', finCurso: '2027-03-31' });
  const s = b.toString('latin1');
  assert.ok(s.startsWith('%PDF-1.4') && s.trimEnd().endsWith('%%EOF'));
  assert.ok(s.includes('La cuenta es temporal: descarga tu trabajo'));
  assert.ok(s.includes('marta.serra@edu.laplaceta.org'));
  assert.ok(s.includes('OneDrive de 100 MB'));
  const start = Number(s.match(/startxref\n(\d+)/)[1]);
  assert.equal(s.slice(start, start + 4), 'xref');
});

test('office: migracion con una dotacion vigente por alumno, RLS de solo lectura propia y sin escritura de clientes', () => {
  const sql = readFileSync(join(ROOT, 'supabase/migrations/0003_office_temp.sql'), 'utf8');
  assert.match(sql, /create unique index dotaciones_office_temp_una_vigente\s+on public\.dotaciones_office_temp \(usuario_id\) where estado in \('pendiente', 'activa', 'error'\)/);
  assert.match(sql, /add column requiere_office_temp boolean not null default false/);
  assert.match(sql, /using \(usuario_id = auth\.uid\(\)\)/);
  assert.ok(!/grant[^;]*(insert|update|delete)[^;]*dotaciones_office_temp/i.test(sql));
  assert.ok(!/password|contrasena/i.test(sql.replace(/--.*$/gm, '')), 'no hay columna de contrasena');
  assert.ok(readFileSync(join(ROOT, 'supabase/migrations/0003_office_temp.down.sql'), 'utf8').includes('drop table if exists public.dotaciones_office_temp'));
});
