import { test } from 'node:test';
import assert from 'node:assert/strict';
import { buildMime, rawGmail, encodeHeader, direccion, parseFrom } from '../api/_lib/email/mime.mjs';
import { createGmail, QuotaError, AuthError, SendError, gmailConfigurado } from '../api/_lib/email/gmail.mjs';
import { render, h } from '../api/_lib/email/templates.mjs';
import { firma, verifica, urlBaja } from '../api/_lib/email/tokens.mjs';

const ENV = { GMAIL_CLIENT_ID: 'id', GMAIL_CLIENT_SECRET: 'secreto', GMAIL_REFRESH_TOKEN: 'refresco', GMAIL_SENDER: 'PlacetaEDU <edu@example.org>' };
const dec = (raw) => Buffer.from(raw.replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8');
const resp = (c, s = 200) => new Response(JSON.stringify(c), { status: s });

/* ---------- MIME ---------- */
test('MIME: asunto con acentos codificado (RFC 2047) y palabras de menos de 76 caracteres', () => {
  const s = encodeHeader('Tu certificado de «Competencia digital para el empleo» ya está disponible · enhorabuena');
  for (const w of s.split(/\r\n /)) assert.ok(w.length <= 75, w);
  assert.match(s, /^=\?UTF-8\?B\?/);
  const dec2 = s.split(/\r\n /).map((w) => Buffer.from(w.slice(10, -2), 'base64').toString()).join('');
  assert.equal(dec2, 'Tu certificado de «Competencia digital para el empleo» ya está disponible · enhorabuena');
});
test('MIME: rechaza inyeccion de cabeceras y direcciones invalidas', () => {
  assert.throws(() => encodeHeader('Hola\r\nBcc: malo@x.com'), /no valida/);
  assert.throws(() => direccion('', 'no-es-correo'), /no valida/);
  assert.throws(() => direccion('', 'a@b.c\r\nBcc: x@y.z'), /no valida/);
  assert.throws(() => buildMime({ from: 'a@b.co', to: 'c@d.co', subject: 's', text: 't', html: 'h', headers: { 'X-A\r\nBcc': 'v' } }), /no valido/);
  assert.throws(() => buildMime({ from: 'a@b.co', to: 'c@d.co', subject: 's', text: 't', html: 'h', headers: { 'X-A': 'v\r\nBcc: x@y.zz' } }), /no valida/);
});
test('MIME: parseFrom y nombres con acentos', () => {
  assert.deepEqual(parseFrom('PlacetaEDU <edu@example.org>'), { nombre: 'PlacetaEDU', email: 'edu@example.org' });
  assert.equal(parseFrom('solo@example.org').email, 'solo@example.org');
  assert.match(direccion('María Núñez', 'maria@example.org'), /^=\?UTF-8\?B\?.*\?= <maria@example\.org>$/);
});
test('MIME: alternativa texto/html y adjunto PDF en base64', () => {
  const pdf = Buffer.from('%PDF-1.4 prueba');
  const m = buildMime({ from: ENV.GMAIL_SENDER, to: '"Marta" <marta@example.org>', subject: 'Prueba ñ', text: 'Texto ñ', html: '<p>HTML ñ</p>', attachments: [{ filename: 'certificado-PEDU-1.pdf', contentType: 'application/pdf', data: pdf }], headers: { 'List-Unsubscribe': '<https://x>' } });
  assert.match(m, /^From: "PlacetaEDU" <edu@example\.org>\r\n/); assert.match(m, /Content-Type: multipart\/mixed; boundary="mix_/);
  assert.match(m, /Content-Type: multipart\/alternative/); assert.match(m, /Content-Type: text\/plain; charset="UTF-8"/); assert.match(m, /Content-Type: text\/html; charset="UTF-8"/);
  assert.match(m, /Content-Disposition: attachment; filename="certificado-PEDU-1\.pdf"/); assert.match(m, /List-Unsubscribe: <https:\/\/x>/);
  assert.ok(m.includes(pdf.toString('base64'))); assert.ok(!/[^\r]\n/.test(m.replace(/\r\n/g, '')) );
  for (const l of m.split('\r\n')) assert.ok(l.length <= 998);
  assert.equal(dec(rawGmail(m)), m);
});
test('MIME: sin adjuntos es multipart/alternative', () => {
  const m = buildMime({ from: 'a@b.co', to: 'c@d.co', subject: 's', text: 't', html: 'h' });
  assert.match(m, /Content-Type: multipart\/alternative/); assert.ok(!/multipart\/mixed/.test(m));
});

/* ---------- Plantillas ---------- */
const base = { site: 'https://edu.example.org', nombre: 'Marta Puig Serra' };
const datos = {
  recordatorio: { ...base, curso: 'Fundamentos de redes', slug: 'fundamentos-de-redes', dias: 10, hechas: 4, total: 10, siguiente: 'Tu primera red', plazo: { titulo: 'Entrega', fecha: '2026-11-24' }, urlBaja: 'https://edu.example.org/api/email/baja?u=1&t=2' },
  certificado: { ...base, curso: 'Python esencial', nota: 79.5, minimo: 60, codigo: 'PEDU-2026-AAAAAA', fecha: '2026-11-20', cisco: false, entidad: 'IES Can Rull' },
  aviso: { ...base, titulo: 'Nueva convocatoria abierta', texto: 'Ya puedes apuntarte.\nDesde tu campus.' },
  matricula: { ...base, curso: 'Fundamentos de redes', horas: 20, fecha: '2026-11-30' },
  nota_final: { ...base, curso: 'Fundamentos de redes', nota: 82, minimo: 60, superado: true },
  boletin: { ...base, comercial: true, urlBaja: '#baja', cursos: [{ titulo: 'Fundamentos de redes', resumen: 'Cómo se conectan los equipos.', slug: 'fundamentos-de-redes' }, { titulo: 'Seguridad digital', resumen: 'Protege tus cuentas.', slug: 'seguridad-digital-basica' }, { titulo: 'Programación inicial', resumen: 'Tus primeros programas.', slug: 'introduccion-a-la-programacion' }] },
  mensaje: { ...base, asunto: 'Reunión de instructores', texto: 'Nos vemos el viernes.', comercial: false },
  cisco_alta: { ...base, curso: 'Fundamentos de redes', usuario: 'marta@example.org', clase: 'Redes · IES', fecha: '2026-11-18' },
  notas_modulo: { ...base, curso: 'Fundamentos de redes', modulo: 'Direccionamiento', nota: 80, minimo: 60, modo: 'auto', actividades: [{ titulo: 'Test', peso: 10, nota: 80 }, { titulo: 'Lab', peso: 20, nota: null }] }
};
test('las nueve plantillas devuelven asunto, HTML de marca y version de texto', () => {
  for (const [n, d] of Object.entries(datos)) {
    const r = render(n, d);
    assert.ok(r.subject.length > 10, n); assert.match(r.html, /<html lang="es">/); assert.match(r.html, /name="color-scheme" content="light dark"/); assert.match(r.html, /prefers-color-scheme:dark/); assert.match(r.html, /Plus Jakarta Sans/);
    assert.match(r.html, /https:\/\/edu\.example\.org\/img\/logo\.png/); assert.match(r.html, /alt="PlacetaEDU/); assert.ok(r.text.length > 50, n);
    assert.ok(!/gradient|box-shadow|<script/i.test(r.html), `${n}: debe ser plano y sin scripts`);
    assert.match(r.html, /max-width:100%/); assert.match(r.html, /@media only screen and \(max-width:620px\)/);
    assert.ok(!/undefined|NaN|null/.test(r.html + r.text), `${n}: dato sin resolver`);
  }
});
test('las plantillas escapan todo dato dinamico (XSS en nombre, curso o comentario)', () => {
  const mal = '<img src=x onerror=alert(1)>"\'';
  for (const [n, d] of Object.entries(datos)) {
    const r = render(n, { ...d, nombre: mal, curso: mal, modulo: mal, usuario: mal, clase: mal, comentario: mal, entidad: mal, siguiente: mal, instructor: mal, titulo: mal, texto: mal, asunto: mal, destinatario: n === 'mensaje' ? mal : undefined, cursos: [{ titulo: mal, resumen: mal, slug: mal }], modo: 'manual' });
    assert.ok(!r.html.includes('<img src=x'), n); assert.ok(r.html.includes('&lt;img src=x onerror=alert(1)&gt;'), n);
  }
  assert.equal(h('<&>"\''), '&lt;&amp;&gt;&quot;&#39;');
});
test('recordatorio: baja one-click solo si hay enlace y texto adaptado al progreso', () => {
  const r = render('recordatorio', datos.recordatorio);
  assert.equal(r.headers['List-Unsubscribe-Post'], 'List-Unsubscribe=One-Click'); assert.match(r.headers['List-Unsubscribe'], /^<https:\/\/edu\.example\.org\/api\/email\/baja/);
  assert.match(r.html, /Dejar de recibir recordatorios/); assert.match(r.html, /Llevas 4 de 10 unidades \(40 %\)/); assert.match(r.html, /vence el 24 de noviembre de 2026/);
  const sin = render('recordatorio', { ...datos.recordatorio, urlBaja: undefined, hechas: 0, siguiente: undefined, plazo: undefined });
  assert.deepEqual(sin.headers, {}); assert.match(sin.html, /Todavía no has empezado/); assert.ok(!/Dejar de recibir/.test(sin.html));
});
test('certificado: lo de Cisco solo cuando aplica; entidad y nota con coma', () => {
  const no = render('certificado', datos.certificado), si = render('certificado', { ...datos.certificado, cisco: true });
  assert.ok(!/Cisco/.test(no.html + no.text), 'un curso no Cisco no menciona Cisco');
  assert.match(si.html, /Cisco Networking Academy/); assert.match(no.html, /79,5 sobre 100/); assert.match(no.html, /En colaboración con/); assert.match(no.html, /Mikel Alegre Marcos/);
  assert.equal(no.attachmentName, 'certificado-PEDU-2026-AAAAAA.pdf');
});
test('alta Cisco: usuario, clase y enlace a NetAcad', () => {
  const r = render('cisco_alta', datos.cisco_alta);
  for (const s of ['marta@example.org', 'Redes · IES', '18 de noviembre de 2026', 'https://www.netacad.com']) assert.ok(r.html.includes(s), s);
});
test('notas de modulo: automatica o manual, aprobado o no, actividades sin nota', () => {
  const a = render('notas_modulo', datos.notas_modulo), m = render('notas_modulo', { ...datos.notas_modulo, modo: 'manual', instructor: 'Laia Serra', nota: 40, comentario: 'Repasa el tema 2' });
  assert.match(a.html, /Calculada automáticamente/); assert.match(a.html, /Módulo aprobado/); assert.match(a.html, />—</);
  assert.match(m.html, /Calificado por Laia Serra/); assert.match(m.html, /No alcanzas el mínimo/); assert.match(m.html, /Repasa el tema 2/); assert.ok(m.html.includes('#b01c1c'));
  assert.throws(() => render('otra', {}), /desconocida/);
});

/* ---------- Gmail ---------- */
test('Gmail: sin credenciales no se crea el cliente', () => {
  assert.equal(gmailConfigurado({}), false); assert.throws(() => createGmail({}), AuthError); assert.equal(gmailConfigurado(ENV), true);
});
test('Gmail: renueva el token, envia el mensaje en base64url y reutiliza el token', async () => {
  const visto = [];
  const f = async (u, i) => { visto.push([u, i]); return u.includes('oauth2') ? resp({ access_token: 'AT', expires_in: 3600 }) : resp({ id: 'm1', threadId: 't1' }); };
  const g = createGmail(ENV, { fetchImpl: f });
  assert.deepEqual(await g.send('UkFX'), { id: 'm1', threadId: 't1' }); await g.send('UkFX');
  assert.equal(visto.filter(([u]) => u.includes('oauth2')).length, 1);
  const [u, i] = visto[1]; assert.equal(u, 'https://gmail.googleapis.com/gmail/v1/users/me/messages/send'); assert.equal(i.headers.Authorization, 'Bearer AT'); assert.deepEqual(JSON.parse(i.body), { raw: 'UkFX' });
  assert.match(String(visto[0][1].body), /grant_type=refresh_token/); assert.ok(!JSON.stringify(visto.slice(1)).includes('secreto'));
});
test('Gmail: 401 renueva el token y reintenta una vez', async () => {
  let envios = 0, tokens = 0;
  const f = async (u) => { if (u.includes('oauth2')) { tokens++; return resp({ access_token: 'AT' + tokens, expires_in: 3600 }); } envios++; return envios === 1 ? resp({ error: { message: 'caducado' } }, 401) : resp({ id: 'ok' }); };
  assert.equal((await createGmail(ENV, { fetchImpl: f }).send('x')).id, 'ok'); assert.equal(tokens, 2);
});
test('Gmail: limite diario o 429 => QuotaError; invalid_grant => AuthError; 400 => error definitivo; 5xx se reintenta', async () => {
  const con = (envio) => createGmail(ENV, { sleep: async () => {}, fetchImpl: async (u) => (u.includes('oauth2') ? resp({ access_token: 'AT', expires_in: 3600 }) : envio()) });
  await assert.rejects(con(() => resp({ error: { message: 'x', errors: [{ reason: 'dailyLimitExceeded' }] } }, 403)).send('x'), QuotaError);
  await assert.rejects(con(() => resp({ error: { message: 'x' } }, 429)).send('x'), QuotaError);
  await assert.rejects(con(() => resp({ error: { message: 'Invalid To header' } }, 400)).send('x'), (e) => e instanceof SendError && e.retry === false);
  let n = 0; assert.equal((await con(() => (++n < 3 ? resp({ error: { message: 'caido' } }, 503) : resp({ id: 'tras-reintentos' }))).send('x')).id, 'tras-reintentos'); assert.equal(n, 3);
  n = 0; await assert.rejects(con(() => { n++; return resp({ error: { message: 'caido' } }, 500); }).send('x'), (e) => e.retry === true); assert.equal(n, 4);
  await assert.rejects(createGmail(ENV, { fetchImpl: async () => resp({ error: 'invalid_grant' }, 400) }).send('x'), AuthError);
});

/* ---------- Enlaces de baja ---------- */
test('enlaces de baja: firma HMAC, manipulacion y UUID invalido', () => {
  const uid = '123e4567-e89b-12d3-a456-426614174000', s = 'secreto-de-prueba';
  const t = firma(uid, s); assert.equal(t.length, 40); assert.ok(verifica(uid, t, s));
  assert.ok(!verifica(uid, t.replace(/.$/, '0'), s) || t.endsWith('0')); assert.ok(!verifica(uid, t, 'otro')); assert.ok(!verifica('no-uuid', t, s)); assert.ok(!verifica(uid, 'zz', s)); assert.ok(!verifica(uid, t, ''));
  assert.match(urlBaja('https://edu.example.org/', uid, s), /^https:\/\/edu\.example\.org\/api\/email\/baja\?u=123e4567-e89b-12d3-a456-426614174000&t=[0-9a-f]{40}$/);
  assert.throws(() => urlBaja('https://x', 'no-uuid', s));
});
test('promociones: identificadas, con baja de un clic; un mensaje de servicio no la lleva', () => {
  for (const n of ['boletin', 'mensaje']) {
    const r = render(n, { ...datos[n], comercial: true, urlBaja: 'https://edu.example.org/api/email/baja?u=1&tipo=news' });
    assert.match(r.subject, /^Publicidad · /); assert.match(r.html, /Darme de baja/); assert.match(r.text, /Darme de baja: https/);
    assert.equal(r.headers['List-Unsubscribe-Post'], 'List-Unsubscribe=One-Click');
  }
  const s = render('mensaje', datos.mensaje);
  assert.ok(!/Publicidad|Darme de baja/.test(s.subject + s.html)); assert.deepEqual(s.headers, {});
});
test('boletin: cada curso lleva su miniatura PNG y los publicados tienen archivo propio', async () => {
  const { existsSync, readFileSync } = await import('node:fs');
  const r = render('boletin', datos.boletin);
  for (const c of datos.boletin.cursos) assert.ok(r.html.includes(`/img/miniaturas/${c.slug}.png`), c.slug);
  const cursos = JSON.parse(readFileSync(new URL('../src/data/courses.json', import.meta.url)));
  for (const c of [].concat(cursos.courses || cursos)) assert.ok(existsSync(new URL(`../src/img/miniaturas/${c.slug}.png`, import.meta.url)), `falta la miniatura de ${c.slug}: ejecuta scripts/miniaturas.py`);
  assert.ok(existsSync(new URL('../src/img/miniaturas/generica.png', import.meta.url)));
});
