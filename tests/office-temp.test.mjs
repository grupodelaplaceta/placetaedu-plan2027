import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { crearServicio, baseUpn, passwordTemporal } from '../api/_lib/office/servicio.mjs';
import { crearGraph, GraphError } from '../api/_lib/office/graph.mjs';
import { leerConfig } from '../api/_lib/office/config.mjs';
import { crearRepo } from '../api/_lib/office/repo.mjs';
import { crearCorreo } from '../api/_lib/office/correo.mjs';
import { handle as cronOffice } from '../api/cron/office-temp.mjs';
import { actualizacion } from '../scripts/gen-compartida.mjs';
import { dotacionOfficePdf } from '../scripts/pdf.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const SKU = { skuId: 'sku-1', skuPartNumber: 'O365_BUSINESS_ESSENTIALS', servicePlans: [
  { servicePlanId: 'p-exo', servicePlanName: 'EXCHANGE_S_STANDARD' }, { servicePlanId: 'p-spo', servicePlanName: 'SHAREPOINTSTANDARD' }, { servicePlanId: 'p-wac', servicePlanName: 'SHAREPOINTWAC' }, { servicePlanId: 'p-teams', servicePlanName: 'TEAMS1' }] };
const CONFIG = { dominio: 'edu.laplaceta.org', sku: 'O365_BUSINESS_ESSENTIALS', planesDeshabilitados: ['EXCHANGE_S_STANDARD', 'TEAMS1'], usageLocation: 'ES' };

// Dobles en memoria de la base de datos y de Microsoft Graph
function escenario({ libres = 5, curso = {}, alumno = {}, matricula = {}, fallos = {}, nuevas = [] } = {}) {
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
    altasPendientes: async () => filas.filter((f) => f.estado === 'error' || (f.estado === 'activa' && !f.correo_enviado)).map((f) => ({ ...f })),
    altasNuevas: async () => nuevas.filter((e) => !filas.some((f) => f.enrollment_id === e))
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

const ENV = { MS_TENANT_ID: 't', MS_CLIENT_ID: 'c', MS_CLIENT_SECRET: 's', OFFICE_TEMP_SKU: 'X', PUBLIC_SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'k' };
test('office: configuracion exige variables y desactiva correo y Teams por defecto (OneDrive con cuota minima)', () => {
  assert.throws(() => leerConfig({}), /MS_TENANT_ID/);
  assert.throws(() => leerConfig({ ...ENV, SUPABASE_SERVICE_ROLE_KEY: '' }), /Supabase/);
  const c = leerConfig(ENV);
  assert.equal(c.servicio.dominio, 'edu.laplaceta.org');
  assert.deepEqual(c.servicio.planesDeshabilitados, ['EXCHANGE_S_STANDARD', 'TEAMS1']);
  assert.equal(c.servicio.purgar, true);
});

test('office: PDF de alta valido con aviso de borrado', () => {
  const b = dotacionOfficePdf({ nombre: 'Marta Puig Serra', curso: 'Excel desde cero', upn: 'marta.serra@edu.laplaceta.org', password: 'Ab3#kP9q-Xm2=Rt7', fecha: '2026-12-15', finCurso: '2027-03-31', fontDir: join(ROOT, 'no-existe') });
  const s = b.toString('latin1');
  assert.ok(s.startsWith('%PDF-1.4') && s.trimEnd().endsWith('%%EOF'));
  assert.ok(s.includes('La cuenta es temporal: descarga tu trabajo'));
  assert.ok(s.includes('marta.serra@edu.laplaceta.org'));
  assert.ok(s.includes('OneDrive de 100 MB'));
  const start = Number(s.match(/startxref\n(\d+)/)[1]);
  assert.equal(s.slice(start, start + 4), 'xref');
});

test('office: migracion 0033 con una dotacion vigente por persona, RLS de solo lectura propia y funciones solo del servidor', () => {
  const sql = readFileSync(join(ROOT, 'supabase/migrations/0033_office_temp.sql'), 'utf8'), codigo = sql.replace(/--.*$/gm, '');
  assert.match(sql, /create unique index dotaciones_office_temp_una_vigente\s+on public\.dotaciones_office_temp \(usuario_id\) where estado in \('pendiente', 'activa', 'error'\)/);
  assert.match(sql, /add column requiere_office_temp boolean not null default false/);
  assert.match(sql, /usuario_id uuid not null references public\.users \(id\)/);
  assert.match(sql, /using \(usuario_id = auth\.uid\(\) or public\.has_role\('admin'\)\)/);
  assert.ok(!/grant[^;]*(insert|update|delete)[^;]*dotaciones_office_temp/i.test(codigo));
  assert.ok(!/password|contrasena/i.test(codigo), 'no hay columna de contrasena');
  const funciones = [...codigo.matchAll(/create function (public\.office_temp_\w+)/g)].map((m) => m[1]);
  assert.equal(funciones.length, 9);
  for (const trozo of codigo.split('create function ').slice(1)) assert.match(trozo.split('$$')[0], /security definer set search_path = ''/, trozo.slice(0, 40));
  const [revoca] = codigo.match(/revoke all on function[^;]+;/), [concede] = codigo.match(/grant execute on function[^;]+;/);
  for (const f of funciones) { assert.ok(revoca.includes(f + '('), `${f} revocada`); assert.ok(concede.includes(f + '('), `${f} concedida`); }
  assert.match(revoca, /from public, anon, authenticated;$/);
  assert.match(concede, /to service_role;$/);
  assert.ok(readFileSync(join(ROOT, 'supabase/migrations/0033_office_temp.down.sql'), 'utf8').includes('drop table if exists public.dotaciones_office_temp'));
});

test('office: la actualizacion compartida 0033 va al esquema placetaedu y quita las funciones a edu_user', () => {
  const sql = actualizacion('0033');
  assert.match(sql, /references placetaedu\.users \(id\)/);
  assert.match(sql, /to edu_server;/);
  assert.match(sql, /revoke execute on function placetaedu\.office_temp_matricula\(uuid\)[^;]*placetaedu\.office_temp_para_baja\(\) from edu_user;/);
  assert.match(sql, /if to_regclass\('placetaedu\.dotaciones_office_temp'\) is not null then raise exception/);
});

test('office: barrido da de alta las matriculas nuevas de cursos con Office', async () => {
  const { svc, filas, correos } = escenario({ nuevas: ['e1'] });
  const r = await svc.barrido();
  assert.equal(r.altas, 1);
  assert.equal(filas[0].enrollment_id, 'e1');
  assert.equal(correos.length, 1);
  assert.equal((await svc.barrido()).altas, 0, 'no repite');
});

test('office: el repositorio usa solo funciones con el perfil del esquema compartido y marca el conflicto 409', async () => {
  const llamadas = [];
  const env = { PUBLIC_SUPABASE_URL: 'https://x.supabase.co/', PUBLIC_SUPABASE_SCHEMA: 'placetaedu', PUBLIC_SUPABASE_ANON_KEY: 'sb_publishable_x', SUPABASE_JWT_SECRET: 'z'.repeat(40) };
  const respuestas = {
    office_temp_matricula: [200, [{ id: 'e1', usuario_id: 'u1', curso_id: 'c1', estado: 'active', titulo: 'Excel', requiere_office_temp: true, ends_at: null }]],
    office_temp_vigente: [200, []],
    office_temp_upn_usado: [200, true],
    office_temp_crea: [409, { code: '23505', message: 'duplicate key' }],
    office_temp_altas_nuevas: [200, ['e7', 'e8']]
  };
  const repo = crearRepo(env, async (url, init) => {
    const nombre = url.split('/rpc/')[1]; llamadas.push([url, init]);
    const [status, cuerpo] = respuestas[nombre]; return new Response(JSON.stringify(cuerpo), { status });
  });
  assert.deepEqual(await repo.matricula('e1'), { id: 'e1', usuario_id: 'u1', curso_id: 'c1', estado: 'active', curso: { titulo: 'Excel', requiere_office_temp: true, ends_at: null } });
  assert.equal(await repo.vigente('u1'), null);
  assert.equal(await repo.upnUsado('a@edu.laplaceta.org'), true);
  await assert.rejects(repo.crear({ usuario_id: 'u1', curso_id: 'c1', enrollment_id: 'e1', email_personal: 'a@b.c', upn_microsoft: 'a.b@edu.laplaceta.org' }), (e) => e.conflicto === true);
  assert.deepEqual(await repo.altasNuevas(), ['e7', 'e8']);
  for (const [url, init] of llamadas) {
    assert.match(url, /^https:\/\/x\.supabase\.co\/rest\/v1\/rpc\/office_temp_/);
    assert.equal(init.method, 'POST');
    assert.equal(init.headers['Content-Profile'], 'placetaedu');
    assert.match(init.headers.Authorization, /^Bearer ey/);
  }
  assert.deepEqual(JSON.parse(llamadas[3][1].body), { uid: 'u1', cid: 'c1', eid: 'e1', mail: 'a@b.c', upn: 'a.b@edu.laplaceta.org' });
});

test('office: el correo de alta sale por Gmail con el PDF adjunto y texto en HTML escapado', async () => {
  const enviados = [];
  const env = { GMAIL_CLIENT_ID: 'i', GMAIL_CLIENT_SECRET: 's', GMAIL_REFRESH_TOKEN: 'r', GMAIL_SENDER: 'PlacetaEDU <edu@laplaceta.org>' };
  const fetchImpl = async (url, init) => {
    if (url.includes('oauth2')) return new Response(JSON.stringify({ access_token: 'tok', expires_in: 3600 }), { status: 200 });
    enviados.push(JSON.parse(init.body).raw); return new Response(JSON.stringify({ id: 'm1' }), { status: 200 });
  };
  await crearCorreo(env, { fetchImpl })({ para: 'marta@example.org', asunto: 'Tu cuenta temporal de Office para «Excel»', texto: 'Hola <Marta>:\n\nUsuario: a.b@edu.laplaceta.org', adjuntos: [{ nombre: 'cuenta-office-temporal.pdf', tipo: 'application/pdf', contenido: Buffer.from('%PDF-1.4') }] });
  const mime = Buffer.from(enviados[0].replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8');
  assert.match(mime, /To: marta@example\.org/);
  assert.match(mime, /Content-Disposition: attachment; filename="cuenta-office-temporal\.pdf"/);
  const html = Buffer.from(mime.split('text/html; charset="UTF-8"\r\nContent-Transfer-Encoding: base64\r\n\r\n')[1].split('\r\n--')[0].replace(/\r\n/g, ''), 'base64').toString('utf8');
  assert.match(html, /Hola &lt;Marta&gt;:<\/p><p>Usuario/);
});

test('office: el cron exige CRON_SECRET, sin Microsoft configurado no hace nada y no registra datos personales', async () => {
  const pide = (auth) => new Request('https://edu.example/api/cron/office-temp', { headers: auth ? { authorization: auth } : {} });
  const env = { CRON_SECRET: 'x'.repeat(32) };
  assert.equal((await cronOffice(pide(), env)).status, 401);
  assert.equal((await cronOffice(pide('Bearer otro'), env)).status, 401);
  assert.equal((await cronOffice(pide(`Bearer ${'x'.repeat(32)}`), env)).status, 503);
  const registros = [], log = console.log, err = console.error;
  console.log = (m) => registros.push(m); console.error = (m) => registros.push(m);
  try {
    const servicio = { barrido: async () => ({ borradas: 1, altas: 2, errores: [{ resultado: 'error', dotacion: 'd9', error: 'Graph 503' }] }) };
    const r = await cronOffice(pide(`Bearer ${'x'.repeat(32)}`), { ...env, ...ENV }, { servicio });
    assert.equal(r.status, 207);
    assert.deepEqual(await r.json(), { borradas: 1, altas: 2, errores: 1 });
  } finally { console.log = log; console.error = err; }
  assert.ok(registros.every((m) => !/@/.test(m)), 'sin correos en los registros');
});
