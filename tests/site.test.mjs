import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from '../scripts/build.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const DIST = join(ROOT, 'dist');
const pages = build();
const html = (f) => readFileSync(join(DIST, f), 'utf8');

test('todas las paginas tienen lang, title, un h1 y sin marcadores sin resolver', () => {
  for (const f of pages) {
    const h = html(f);
    assert.match(h, /<html lang="es">/, f);
    assert.match(h, /<title>[^<]{5,}<\/title>/, f);
    assert.equal((h.match(/<h1[ >]/g) || []).length, 1, `${f}: debe tener un unico h1`);
    assert.ok(!/\{\{|\}\}/.test(h), `${f}: marcador sin resolver`);
  }
});

test('las imagenes tienen atributo alt y dimensiones (accesibilidad, CLS)', () => {
  for (const f of pages) for (const tag of html(f).match(/<img [^>]*>/g) || []) {
    assert.match(tag, /\salt="/, `${f}: ${tag.slice(0, 60)}`);
    assert.match(tag, /\swidth="\d+"/, f);
  }
});

test('los enlaces internos apuntan a archivos que existen', () => {
  for (const f of pages) {
    const base = dirname(join(DIST, f));
    for (const m of html(f).matchAll(/(?:href|src)="([^"#:]+)(?:#[^"]*)?"/g)) {
      const target = join(base, m[1]);
      assert.ok(existsSync(target), `${f} -> ${m[1]}`);
    }
  }
});

test('cada curso tiene portada plana con la roseta original y sale en el catalogo', () => {
  const courses = JSON.parse(readFileSync(join(ROOT, 'src/data/courses.json'), 'utf8'));
  const cat = html('cursos.html');
  for (const c of courses) {
    assert.ok(cat.includes(`id="${c.slug}"`), c.slug);
    assert.match(cat, new RegExp(`id="${c.slug}"[\\s\\S]*?class="cover k-${c.tone}"`), c.slug);
  }
  assert.ok(existsSync(join(DIST, 'img/rosette-edu.png')));
  assert.match(readFileSync(join(DIST, 'css/app.css'), 'utf8'), /rosette-edu\.png/);
  assert.ok(courses.filter((c) => c.featured).length >= 3);
});

test('existen los cinco textos legales y el pie los enlaza', () => {
  for (const f of ['aviso-legal', 'privacidad', 'cookies', 'condiciones', 'accesibilidad']) {
    assert.ok(pages.includes(`legal/${f}.html`), f);
    assert.ok(html('index.html').includes(`legal/${f}.html`), `pie sin enlace a ${f}`);
  }
});

test('los textos legales citan la normativa clave', () => {
  assert.match(html('legal/aviso-legal.html'), /LSSI-CE/);
  assert.match(html('legal/privacidad.html'), /RGPD/);
  assert.match(html('legal/privacidad.html'), /LOPDGDD/);
  assert.match(html('legal/privacidad.html'), /aepd\.es/);
  assert.match(html('legal/cookies.html'), /22\.2/);
  assert.match(html('legal/condiciones.html'), /14 días/);
  assert.match(html('legal/accesibilidad.html'), /WCAG 2\.2/);
});

test('el aviso legal no enlaza la plataforma ODR cerrada en 2025', () => {
  assert.ok(!/ec\.europa\.eu\/consumers\/odr/.test(html('legal/aviso-legal.html')));
});

test('el sitio no carga recursos de terceros', () => {
  for (const f of pages) {
    const ext = (html(f).match(/(?:src|href)="https?:\/\/[^"]+/g) || []).filter((u) => !u.includes('aepd.es'));
    assert.deepEqual(ext, [], f);
  }
});

test('cabeceras de seguridad definidas sin unsafe-inline', () => {
  const h = readFileSync(join(ROOT, 'src/_headers'), 'utf8');
  for (const k of ['Content-Security-Policy', 'Strict-Transport-Security', 'X-Content-Type-Options', 'Referrer-Policy', 'Permissions-Policy']) assert.ok(h.includes(k), k);
  assert.ok(!/unsafe-(inline|eval)/.test(h));
  assert.match(h, /frame-ancestors 'none'/);
});

test('migraciones: toda tabla de public tiene RLS activado y hay reversion', () => {
  const sql = readdirSync(join(ROOT, 'supabase/migrations')).filter((f) => f.endsWith('.sql') && !f.endsWith('.down.sql')).sort().map((f) => readFileSync(join(ROOT, 'supabase/migrations', f), 'utf8')).join('\n');
  const tablas = [...sql.matchAll(/create table public\.(\w+)/g)].map((m) => m[1]);
  assert.ok(tablas.length >= 18);
  for (const t of tablas) assert.match(sql, new RegExp(`alter table public\\.${t} enable row level security`), t);
  const funciones = sql.split(/\bcreate function\b/).slice(1);
  assert.ok(funciones.length >= 14);
  for (const f of funciones.filter((x) => /security definer/.test(x.split('$$')[0]))) assert.match(f.split('$$')[0], /search_path = ''/, f.slice(0, 40));
  assert.ok(existsSync(join(ROOT, 'supabase/migrations/0001_init.down.sql')));
  assert.ok(!/to anon[^;]*\binsert\b/i.test(sql));
});

test('no hay secretos versionados en .env.example', () => {
  const e = readFileSync(join(ROOT, '.env.example'), 'utf8');
  for (const l of e.split('\n').filter((x) => x && !x.startsWith('#'))) {
    const v = l.split('=')[1] || '';
    assert.ok(v.length < 60 && !/^eyJ/.test(v), l);
  }
});

test('colores planos: la hoja de estilos no usa degradados ni sombras', () => {
  assert.ok(!/gradient|box-shadow|backdrop-filter|color-mix/.test(readFileSync(join(DIST, 'css/app.css'), 'utf8')));
});

test('centro de ayuda multipagina con navegacion y respuestas enlazables', () => {
  const ayuda = pages.filter((f) => f.startsWith('ayuda/'));
  assert.ok(ayuda.length >= 8);
  for (const f of ayuda) assert.match(html(f), /class="ayuda-nav"/, f);
  assert.match(html('ayuda/matricula-y-precios.html'), /1 € a 5 € por estudiante/);
  assert.match(html('ayuda/matricula-y-precios.html'), /id="codigo"/);
  assert.match(html('index.html'), /ayuda\/index\.html/);
});

test('precios: convenio de 1 a 5 euros por estudiante y Cisco segun tipo de curso', () => {
  assert.match(html('cursos.html'), /de 1 € a 5 € por estudiante/);
  assert.match(html('cursos.html'), /depende del tipo de curso/);
  assert.match(html('legal/condiciones.html'), /entre 1 € y 5 €/);
});

test('el logo de Cisco se muestra con su archivo original y alt', () => {
  assert.ok(existsSync(join(DIST, 'img/cisco.png')));
  assert.match(html('index.html'), /alt="Cisco Networking Academy"/);
});

test('portada: muestra de certificado y PDF de ejemplo valido', () => {
  assert.match(html('index.html'), /class="cert"/);
  const f = join(DIST, 'ejemplo/certificado-ejemplo.pdf');
  const b = readFileSync(f), s = b.toString('latin1');
  assert.ok(s.startsWith('%PDF-1.4') && s.trimEnd().endsWith('%%EOF'));
  const start = Number(s.match(/startxref\n(\d+)/)[1]);
  assert.equal(s.slice(start, start + 4), 'xref');
  const n = Number(s.match(/xref\n0 (\d+)/)[1]);
  const offs = [...s.slice(start).matchAll(/(\d{10}) 00000 n/g)].map((m) => Number(m[1]));
  assert.equal(offs.length, n - 1);
  offs.forEach((o, i) => assert.equal(s.slice(o, o + String(i + 1).length + 6), `${i + 1} 0 obj`));
});

test('migracion: matricula simbolica por grupo entre 100 y 500 centimos', () => {
  const sql = readFileSync(join(ROOT, 'supabase/migrations/0001_init.sql'), 'utf8');
  assert.match(sql, /enrollment_fee_cents int not null default 0 check \(enrollment_fee_cents = 0 or enrollment_fee_cents between 100 and 500\)/);
});

test('examenes: las respuestas correctas no son accesibles desde el cliente', () => {
  const sql = readFileSync(join(ROOT, 'supabase/migrations/0002_campus.sql'), 'utf8');
  assert.ok(!/grant[^;]*(exam_answer_keys|exam_questions)/i.test(sql.replace(/revoke[^;]*;/gi, '')));
  assert.match(sql, /revoke all on[^;]*exam_answer_keys/);
  assert.ok(!/create policy[^;]*on public\.(exam_answer_keys|exam_questions)/.test(sql));
  assert.ok(!/options[^;]*correct/.test(sql.split('create table public.exam_answer_keys')[0].split('create table public.exam_questions')[1] || ''));
  for (const f of ['start_exam_attempt', 'exam_question', 'exam_answer', 'exam_finish', 'course_grade']) assert.match(sql, new RegExp(`create function public\\.${f}`));
});

test('campus de demostracion: carrusel con +, calendario, notificaciones, notas y certificados', () => {
  const h = html('demo/campus.html');
  for (const s of ['class="carrusel"', 'mas-card', 'class="cal"', 'id="notificaciones"', 'id="calificaciones"', 'id="mis-certificados"', 'Cisco · Error', 'Cisco · Pendiente', 'Cisco · Alta confirmada']) assert.ok(h.includes(s), s);
  assert.match(h, /progress class="pg" value="4" max="10"/);
  assert.match(h, /class="ev examen"/);
});

test('entorno de curso: pantalla de carga, indice, todos los tipos de contenido y examen', () => {
  const h = html('demo/curso.html');
  for (const s of ['class="splash run"', 'class="indice"', 'id="u-1-2"', 'id="u-1-3"', 'data-quiz', 'id="u-2-2"', 'id="examen"', 'Protecciones contra el fraude']) assert.ok(h.includes(s), s);
  for (const k of ['Teoría', 'Vídeo', 'Imágenes', 'Cuestionario', 'Laboratorio']) assert.ok(h.includes(`<small>${k}</small>`), k);
  assert.match(h, /alt|aria-label="Topología/);
});

test('el js de demostracion no usa innerHTML ni eval', () => {
  const j = readFileSync(join(ROOT, 'src/js/campus-demo.js'), 'utf8');
  assert.ok(!/innerHTML|eval\(|document\.write/.test(j));
});

test('las miniaturas generadas son identicas en catalogo, campus, notificaciones y curso', () => {
  const cat = html('cursos.html'), campus = html('demo/campus.html'), curso = html('demo/curso.html');
  const cover = (slug) => cat.match(new RegExp(`id="${slug}"[^>]*>(<div class="cover[\\s\\S]*?</span></div>)`))[1];
  for (const s of ['fundamentos-de-redes', 'primeros-pasos-con-ia', 'seguridad-digital-basica', 'introduccion-a-la-programacion', 'ciberseguridad-esencial']) {
    assert.ok(campus.includes(cover(s)), `campus sin la miniatura de ${s}`);
  }
  assert.ok(curso.includes(cover('fundamentos-de-redes')));
  assert.ok(!/cover chico/.test(campus));
});

test('interfaz de superficies solidas: sin bordes en tarjetas, paneles, campos ni botones', () => {
  const css = readFileSync(join(DIST, 'css/app.css'), 'utf8').split('Superficie: colores')[1];
  for (const sel of ['.btn{border:0', '.course,.cover', 'input{border:0', 'fieldset{border:0']) assert.ok(css.includes(sel), sel);
});

test('vercel.json: build, salida y cabeceras coherentes con _headers', () => {
  const v = JSON.parse(readFileSync(join(ROOT, 'vercel.json'), 'utf8'));
  assert.equal(v.outputDirectory, 'dist');
  assert.equal(v.buildCommand, 'npm run build');
  const todas = v.headers.flatMap((h) => h.headers.map((x) => [x.key, x.value]));
  const hv = Object.fromEntries(todas);
  const fichero = readFileSync(join(ROOT, 'src/_headers'), 'utf8');
  for (const k of ['Content-Security-Policy', 'Strict-Transport-Security', 'X-Content-Type-Options', 'Referrer-Policy', 'Permissions-Policy', 'Cross-Origin-Opener-Policy']) {
    assert.ok(hv[k], `falta ${k} en vercel.json`);
    assert.ok(fichero.includes(`${k}: ${hv[k]}`), `${k} difiere entre vercel.json y _headers`);
  }
  assert.ok(!/unsafe-(inline|eval)/.test(hv['Content-Security-Policy']));
  const csp = v.headers.find((h) => h.headers.some((x) => x.key === 'Content-Security-Policy'));
  assert.ok(csp.source.includes('ejemplo'), 'el PDF de ejemplo debe quedar fuera de la CSP de paginas');
  assert.equal(JSON.parse(readFileSync(join(ROOT, 'package.json'), 'utf8')).engines.node, '22.x');
});

test('robots.txt cierra el sitio a buscadores hasta publicar', () => {
  assert.match(readFileSync(join(ROOT, 'src/robots.txt'), 'utf8'), /Disallow: \/\s*$/m);
});

test('alta Cisco manual: cola y registro solo para el equipo, con notificacion', () => {
  const sql = readFileSync(join(ROOT, 'supabase/migrations/0002_campus.sql'), 'utf8');
  assert.match(sql, /create function public\.staff_cisco_update/);
  assert.match(sql, /if not public\.has_role\('admin'\) then raise exception 'Solo el equipo/);
  assert.match(sql, /insert into public\.notifications/);
  assert.match(sql, /create view public\.cisco_queue with \(security_invoker = true\)/);
  assert.match(sql, /create trigger enrollment_cisco/);
  assert.ok(!/grant[^;]*\binsert\b[^;]*cisco_enrollments/i.test(sql));
  const down = readFileSync(join(ROOT, 'supabase/migrations/0002_campus.down.sql'), 'utf8');
  assert.match(down, /drop function if exists public\.staff_cisco_update/);
});

test('el campus muestra la gestion manual de Cisco y la ayuda la explica', () => {
  const h = html('demo/campus.html');
  assert.match(h, /Gestión de altas en Cisco/);
  assert.match(h, /data-role="adm"/);
  assert.match(html('ayuda/cisco-networking-academy.html'), /de forma manual/);
  assert.match(html('legal/privacidad.html'), /de forma manual/);
});
