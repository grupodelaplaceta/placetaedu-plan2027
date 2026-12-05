// Generador estatico sin dependencias. Uso: node scripts/build.mjs  ->  dist/
import { readFileSync, writeFileSync, mkdirSync, readdirSync, cpSync, rmSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { glyph, glyphInner } from './covers.mjs';
import { certificadoPdf } from './pdf.mjs';
import { render } from '../api/_lib/email/templates.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const SRC = join(ROOT, 'src'), DIST = join(ROOT, 'dist');
export const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
export const MOD = {
  open: { tag: 'Gratis', cls: '', precio: 'Gratis · empieza cuando quieras', nombre: 'Curso abierto' },
  convenio: { tag: 'Con tu centro', cls: 'conv', precio: 'Se acuerda con tu centro', nombre: 'Curso por convenio' },
  cisco: { tag: 'Cisco NetAcademy', cls: 'cisco', precio: 'Matrícula Cisco: depende del tipo de curso', nombre: 'Curso Cisco Networking Academy' }
};
const TONOS = { a: '#6c75ff', b: '#b9bdff', c: '#00a6d6', d: '#e4e5ff' };
const KIND = { 'Teoría': 'teoria', 'Vídeo': 'video', 'Imágenes': 'imagenes', 'Cuestionario': 'cuestionario', 'Laboratorio': 'laboratorio' };

export const coverHtml = (c) => `<div class="cover k-${c.tone}" aria-hidden="true">${glyph(c.glyph)}<span class="rosette"></span></div>`;

// Portada autonoma en SVG (para otras webs, p. ej. Placeta Joven): misma composicion, roseta original incrustada sin modificar.
// Los cursos exclusivos de Placeta Joven usan sus colores (fondo oscuro, verde y blanco), sin logotipo ni roseta.
export function coverSvg(c, rosetaB64) {
  if (c.audience === 'placeta_joven') {
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 480 300" width="480" height="300" role="img" aria-label="${esc(c.title)} · Placeta Joven">` +
      `<rect width="480" height="300" fill="#0b0714"/><rect x="0" y="276" width="480" height="24" fill="#00c164"/><path d="M337.3 138.0L338.6 142.3L339.8 146.7L343.0 151.6L345.9 156.7L347.2 161.8L347.5 166.8L346.8 171.7L345.2 176.3L342.1 180.3L337.5 183.5L332.8 186.3L327.4 188.5L323.3 191.1L320.3 194.2L317.7 197.7L316.2 201.9L315.5 207.2L315.0 213.0L313.7 218.4L311.0 222.7L307.7 226.3L303.8 229.1L299.4 231.2L294.2 231.8L289.0 232.1L283.6 231.5L278.3 230.6L273.5 230.1L269.2 230.8L265.6 233.4L262.0 237.3L258.2 241.0L253.9 243.9L249.6 247.4L244.9 249.2L240.0 249.3L235.1 249.2L230.4 247.4L226.1 243.9L222.1 239.6L218.2 236.6L214.4 233.4L210.3 232.2L206.2 230.8L201.7 230.6L196.7 230.8L191.0 232.1L185.8 231.8L180.6 231.2L176.2 229.1L172.3 226.3L169.4 222.1L167.3 217.3L166.0 212.0L165.0 206.7L164.4 201.5L163.4 196.8L161.5 192.9L157.3 190.7L152.6 188.5L147.2 186.3L142.5 183.5L138.6 180.0L135.4 176.1L134.6 171.2L133.2 166.6L133.5 161.6L135.5 156.4L138.5 151.4L140.9 146.7L142.1 142.3L142.0 138.0L141.4 133.7L140.9 129.3L138.5 124.6L135.5 119.6L133.5 114.4L132.5 109.2L133.2 104.3L135.4 99.9L138.6 96.0L142.5 92.5L148.5 90.4L152.6 87.5L156.7 84.9L159.7 81.8L162.3 78.3L164.4 74.5L166.1 70.3L166.5 64.5L167.3 58.7L169.4 53.9L172.3 49.7L176.2 46.9L180.6 44.8L185.8 44.2L191.0 43.9L196.7 45.2L201.9 46.1L206.5 45.9L210.5 44.5L214.6 43.3L218.3 40.2L222.1 36.4L226.1 32.1L230.5 29.4L235.1 26.8L240.0 26.7L244.9 26.8L249.6 28.6L253.9 32.1L258.2 35.0L261.8 39.4L265.6 42.6L269.5 44.5L273.5 45.9L278.1 46.1L283.3 45.2L289.0 43.9L294.2 44.2L299.4 44.8L303.8 46.9L307.7 49.7L311.0 53.3L313.7 57.6L315.0 63.0L315.0 69.3L316.2 74.1L317.7 78.3L320.3 81.8L323.3 84.9L327.4 87.5L332.8 89.7L337.5 92.5L342.1 95.7L345.2 99.7L346.8 104.3L347.5 109.2L347.2 114.2L345.9 119.3L343.0 124.4L339.8 129.3L338.6 133.7Z" fill="#00c164"/>` +
      `<g transform="translate(158 56) scale(1.63)" color="#0b0714" fill="none" stroke="#0b0714" stroke-width="5" stroke-linecap="round" stroke-linejoin="round">${glyphInner(c.glyph)}</g></svg>`;
  }
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 480 300" width="480" height="300" role="img" aria-label="${esc(c.title)}">` +
    `<rect width="480" height="300" fill="${TONOS[c.tone]}"/>` +
    `<g transform="translate(38 68) scale(1.63)" color="#1b0a5e" fill="none" stroke="#1b0a5e" stroke-width="5" stroke-linecap="round" stroke-linejoin="round">${glyphInner(c.glyph)}</g>` +
    `<image x="229" y="39" width="222" height="222" href="data:image/png;base64,${rosetaB64}"/></svg>`;
}

export function card(c, root, withId, decor = false) {
  const m = c.cisco ? { ...MOD.cisco, tag: 'Incluye Cisco' } : MOD[c.modality];   // curso propio con Cisco opcional
  return `<article class="course"${withId ? ` id="${esc(c.slug)}"` : ''}>` + coverHtml(c) +
    `<div class="body"><span class="tag ${m.cls}">${m.tag}</span><h3>${esc(c.title)}</h3><p>${esc(c.summary)}</p>` +
    `<ul class="meta"><li>${c.hours} h orientativas</li>${c.tipo === 'microcurso' ? '<li>Microcurso</li>' : ''}${c.postbeca ? '<li>Podrías ganar Placetas</li>' : ''}${plazas(c) ? `<li>${plazas(c)} plazas por convocatoria</li>` : '<li>Certificado en PDF</li>'}</ul>` +
    `<p class="precio">${c.convocatorias?.length ? 'Gratis · plazas limitadas por convocatoria' : m.precio}</p>${decor ? '' : `<a class="btn sm" href="${root}cursos/${esc(c.slug)}.html">Ver detalle</a>`}</div></article>`;
}

const unidades = (c) => c.modules.reduce((n, m) => n + m.units.length, 0);
const plazas = (c) => c.convocatorias?.[0]?.plazas || 0;
// La web publica no muestra importes de PostBeca: solo se ven en el campus con PlacetaID vinculado.
const INVITA = (root) => `<div class="panel invita-pz"><p class="invita-t">¿Formas parte de Grupo de La Placeta?</p><p>Podrías ganar Placetas al superar este curso. Vincula tu PlacetaID en el campus para ver si te corresponde y en qué condiciones.</p><p class="legal-pz">Sujeto a presupuesto y a las bases de la PostBeca: aprobar no garantiza el abono. <a href="${root}legal/condiciones.html#postbeca">Condiciones de uso, apartado 4</a>.</p></div>`;
const COMO = {
  open: 'Curso abierto y gratuito. Accede con Google o PlacetaID, apúntate y empieza cuando quieras.',
  convenio: 'Curso para grupos de centros con convenio. Necesitas el código de inscripción que te da tu centro o tu instructor. No se te cobra nada en la plataforma: la participación de la entidad se acuerda con PlacetaEDU.',
  cisco: 'Curso preparado con Cisco Networking Academy. Tras tu matrícula, el equipo de PlacetaEDU tramita tu alta en Cisco a mano y verás el estado en tus notificaciones. La matrícula Cisco depende del tipo de curso.'
};
const CONVOCATORIA = (c) => `${c.tipo === 'microcurso' ? 'Microcurso' : 'Curso'} gratuito por convocatorias de ${plazas(c)} plazas. Entra con Google o PlacetaID y apúntate a la convocatoria abierta: las plazas se asignan por orden de inscripción. ${c.cisco ? `Incluye la opción de hacer el curso «${c.cisco.curso}» de Cisco Networking Academy: lo solicitas desde el curso y te da de alta administración.` : ''} Cada convocatoria tiene su propio certificado.`;
export function detalle(c, root, otros) {
  const m = c.cisco ? { ...MOD.cisco, tag: 'Incluye Cisco' } : MOD[c.modality], n = unidades(c);
  const temario = c.modules.map((mod, i) => `<details class="modulo-d"${i === 0 ? ' open' : ''}><summary><span>Módulo ${i + 1} · ${esc(mod.title)}</span><span class="cuenta">${mod.units.length} unidades</span></summary><ol>${mod.units.map((u) => `<li><span class="k k-${KIND[u.kind]}">${u.kind}</span>${esc(u.title)}</li>`).join('')}</ol></details>`).join('');
  const kinds = [...new Set(c.modules.flatMap((x) => x.units.map((u) => u.kind)))].join(', ').toLowerCase();
  const prog = c.progress === 'units' ? 'en unidades' : 'en porcentaje';
  return `<!--title: ${esc(c.title)} · Curso · PlacetaEDU | desc: ${esc(c.summary)} -->
<section class="detalle"><div class="wrap">
  <p class="migas"><a href="${root}cursos.html">Cursos</a> › ${esc(c.title)}</p>
  <div class="d-cab"><div class="d-cover">${coverHtml(c)}</div>
    <div class="d-info"><span class="tag ${m.cls}">${m.tag}</span><h1>${esc(c.title)}</h1><p class="lead">${esc(c.summary)}</p>
      <ul class="datos-c"><li><b>${c.hours} h</b><span>Duración orientativa</span></li><li><b>${n}</b><span>Unidades</span></li><li><b>${esc(c.level)}</b><span>Nivel</span></li><li><b>${c.min} / 100</b><span>Nota mínima</span></li>${plazas(c) ? `<li><b>${plazas(c)}</b><span>Plazas por convocatoria</span></li>` : ''}</ul>
      <p class="d-cta"><a class="btn main" href="${root}campus.html?curso=${esc(c.slug)}">Empezar el curso</a><a class="btn" href="#temario">Ver el temario</a></p></div></div>
  <div class="d-cuerpo"><article>
    <h2>Sobre este curso</h2><p>${esc(c.description)}</p>
    <h2>Lo que aprenderás</h2><ul class="lista-ok">${c.objectives.map((o) => `<li>${esc(o)}</li>`).join('')}</ul>
    <h2 id="temario">Temario</h2><p class="mut">${n} unidades con ${kinds}${c.exam ? ' y un examen final' : ''}.</p>${temario}${c.exam ? '<p class="examen-d"><b>Examen final</b> con medidas contra el fraude y revisión de incidencias.</p>' : ''}
    <h2>Evaluación y certificado</h2><p>Para aprobar necesitas una nota media de al menos <b>${c.min} sobre 100</b>. Tu progreso se muestra ${prog}. Al aprobar, descargas tu certificado en PDF con un código de verificación${c.modality === 'cisco' ? '. El certificado de Cisco lo expide Cisco bajo sus condiciones' : ''}.</p>
    <h2>Requisitos</h2><p>${esc(c.requirements)}</p></article>
  <aside class="d-lateral"><div class="panel"><h2>Cómo apuntarte</h2><p>${c.convocatorias?.length ? CONVOCATORIA(c) : COMO[c.modality]}</p><p><a class="btn main" href="${root}campus.html?curso=${esc(c.slug)}">Acceder</a></p><p class="mut">¿Dudas? Mira el <a href="${root}ayuda/index.html">centro de ayuda</a>.</p></div>${c.postbeca ? INVITA(root) : ''}</aside></div>
  ${otros.length ? `<h2 class="otros-t">Otros cursos</h2><div class="grid">${otros.map((o) => card(o, root, false)).join('')}</div>` : ''}
</div></section>`;
}

const TIPO = { entrega: 'Entrega', cierre: 'Cierra', examen: 'Examen' };
export function calendario(cal) {
  const [y, m] = cal.mes.split('-').map(Number);
  const dias = new Date(y, m, 0).getDate(), ini = (new Date(y, m - 1, 1).getDay() + 6) % 7;
  const ev = (f) => cal.eventos.filter((e) => e.fecha === f);
  let celdas = '<td class="vacio"></td>'.repeat(ini), n = ini;
  for (let d = 1; d <= dias; d++) {
    const f = `${cal.mes}-${String(d).padStart(2, '0')}`, es = ev(f);
    const cls = [f === cal.hoy ? 'hoy' : '', es.length ? 'con' : ''].join(' ').trim();
    celdas += `<td${cls ? ` class="${cls}"` : ''}><b>${d}</b>${es.map((e) => `<span class="ev ${e.tipo}">${TIPO[e.tipo]}</span>`).join('')}${f === cal.hoy ? '<span class="vh"> (hoy)</span>' : ''}</td>`;
    if (++n % 7 === 0 && d < dias) celdas += '</tr><tr>';
  }
  celdas += '<td class="vacio"></td>'.repeat((7 - (n % 7)) % 7);
  const mes = ['enero','febrero','marzo','abril','mayo','junio','julio','agosto','septiembre','octubre','noviembre','diciembre'][m - 1];
  const dif = (f) => Math.round((new Date(f) - new Date(cal.hoy)) / 864e5);
  const lista = [...cal.eventos].sort((a, b) => a.fecha.localeCompare(b.fecha)).map((e) => {
    const d = dif(e.fecha), cuando = d === 0 ? 'hoy' : d === 1 ? 'mañana' : `en ${d} días`;
    const [, mm, dd] = e.fecha.split('-').map(Number);
    return `<li class="pl ${e.tipo}${d <= 7 ? ' urge' : ''}"><span class="fe"><b>${dd}</b>${['ene','feb','mar','abr','may','jun','jul','ago','sep','oct','nov','dic'][mm - 1]}</span><span><b>${esc(e.titulo)}</b><br><span class="mut">${esc(e.curso)} · ${TIPO[e.tipo]} · ${cuando}</span></span></li>`;
  }).join('');
  return `<div class="tabla-wrap"><table class="cal"><caption>${mes[0].toUpperCase() + mes.slice(1)} de ${y}</caption><thead><tr>${['L','M','X','J','V','S','D'].map((x) => `<th scope="col">${x}</th>`).join('')}</tr></thead><tbody><tr>${celdas}</tr></tbody></table></div><ul class="plazos">${lista}</ul>`;
}

function parse(raw) {
  const m = raw.match(/^<!--title:\s*(.*?)\s*\|\s*desc:\s*(.*?)(?:\s*\|\s*robots:\s*(.*?))?\s*-->\s*/s);
  if (!m) throw new Error('Falta el comentario title/desc en la pagina');
  return { title: m[1], description: m[2], robots: m[3] || 'index,follow', body: raw.slice(m[0].length) };
}

export function build() {
  const courses = JSON.parse(readFileSync(join(SRC, 'data/courses.json'), 'utf8'));
  const pub = courses.filter((c) => c.audience === 'public' && !c.retirado && !c.interno);   // los retirados siguen para certificados y demo, y los internos (solo con codigo) no salen en el catalogo publico
  const certs = JSON.parse(readFileSync(join(SRC, 'data/certificados.json'), 'utf8'));
  rmSync(DIST, { recursive: true, force: true });
  for (const d of ['ejemplo', 'covers', 'legal', 'ayuda', 'demo', 'cursos', 'js']) mkdirSync(join(DIST, d), { recursive: true });
  for (const f of ['css', 'img', 'fonts', 'js', 'embed', 'openapi', 'app', '.well-known', 'descargas']) if (existsSync(join(SRC, f))) cpSync(join(SRC, f), join(DIST, f), { recursive: true });
  for (const f of ['_headers', 'robots.txt', 'manifest.webmanifest']) if (existsSync(join(SRC, f))) cpSync(join(SRC, f), join(DIST, f));

  // Portadas autonomas (todas, incluidas las exclusivas, que consume la API)
  const roseta = readFileSync(join(SRC, 'img/rosette-edu.png')).toString('base64');
  for (const c of courses) writeFileSync(join(DIST, 'covers', c.slug + '.svg'), coverSvg(c, roseta));
  // Cada convocatoria (slug-codigo) usa la portada de su curso base; las nuevas que cree administracion caen en la generica del campus.
  for (const c of courses) for (const v of c.convocatorias || []) writeFileSync(join(DIST, 'covers', `${c.slug}-${v.codigo.toLowerCase()}.svg`), coverSvg(c, roseta));

  // Certificados PDF de ejemplo (descargables), uno por certificado de la demostracion
  for (const k of certs) {
    const c = courses.find((x) => x.slug === k.curso);
    const pdf = certificadoPdf({ nombre: k.nombre, curso: c.title, horas: c.hours, fecha: k.fecha, codigo: k.codigo, nota: k.nota, minimo: c.min, modalidad: MOD[c.modality].nombre, cisco: c.modality === 'cisco', muestra: true, firma: false, entidad: k.entidad ? { nombre: k.entidad.nombre, logo: join(ROOT, k.entidad.logo) } : null });
    writeFileSync(join(DIST, 'ejemplo', `certificado-${k.codigo}.pdf`), pdf);
    if (k.curso === 'fundamentos-de-redes') writeFileSync(join(DIST, 'ejemplo/certificado-ejemplo.pdf'), pdf);
  }

  // Datos de muestra para la pagina de verificacion cuando no hay servicio de cuentas
  mkdirSync(join(DIST, 'data'), { recursive: true });
  writeFileSync(join(DIST, 'data/muestras.json'), JSON.stringify(certs.map((k) => ({ codigo: k.codigo, nombre: k.nombre, curso: courses.find((x) => x.slug === k.curso).title, fecha: k.fecha }))));

  // Vistas previas de los correos (datos ficticios). Las imagenes se resuelven de forma relativa a ejemplo/correos/
  mkdirSync(join(DIST, 'ejemplo/correos'), { recursive: true });
  const base = { site: '../..', nombre: 'Marta Puig Serra' };
  const previas = {
    'recordatorio': ['recordatorio', { ...base, curso: 'Fundamentos de redes', dias: 10, hechas: 4, total: 10, siguiente: 'Tu primera red en Packet Tracer', plazo: { titulo: 'Entrega del laboratorio', fecha: '2026-11-24' }, urlBaja: '#baja' }],
    'certificado': ['certificado', { ...base, curso: 'Fundamentos de redes', nota: 81, minimo: 60, codigo: 'PEDU-2026-1D44A8', fecha: '2026-11-20', cisco: true, entidad: 'IES Can Rull' }],
    'cisco-alta': ['cisco_alta', { ...base, curso: 'Fundamentos de redes', usuario: 'marta.puig@ejemplo.org', clase: 'Fundamentos de redes · IES Can Rull', fecha: '2026-11-18' }],
    'aviso': ['aviso', { ...base, titulo: 'Nueva convocatoria abierta', texto: 'Ya puedes apuntarte desde tu campus.' }],
    'matricula': ['matricula', { ...base, curso: 'Fundamentos de redes', horas: 20, fecha: '2026-11-30' }],
    'nota-final': ['nota_final', { ...base, curso: 'Fundamentos de redes', nota: 82, minimo: 60, superado: true }],
    'boletin': ['boletin', { ...base, comercial: true, urlBaja: '#baja', cursos: [{ titulo: 'Fundamentos de redes', resumen: 'Cómo se conectan los equipos.', slug: 'fundamentos-de-redes' }, { titulo: 'Seguridad digital', resumen: 'Protege tus cuentas.', slug: 'seguridad-digital-basica' }, { titulo: 'Programación inicial', resumen: 'Tus primeros programas.', slug: 'introduccion-a-la-programacion' }] }],
    'mensaje': ['mensaje', { ...base, asunto: 'Reunión de instructores', texto: 'Nos vemos el viernes.' }],
    'notas-modulo': ['notas_modulo', { ...base, curso: 'Fundamentos de redes', modulo: 'Introducción a las redes', nota: 80, minimo: 60, modo: 'auto', actividades: [{ titulo: 'Cuestionario: conceptos básicos', peso: 10, nota: 80 }, { titulo: 'Cuestionario: topologías', peso: 10, nota: 80 }] }]
  };
  for (const [f, [tpl, datos]] of Object.entries(previas)) writeFileSync(join(DIST, 'ejemplo/correos', f + '.html'), render(tpl, datos).html);

  // Configuracion publica del cliente (solo valores publicos; nunca claves de servicio)
  writeFileSync(join(DIST, 'js/config.js'), `export default ${JSON.stringify({ supabaseUrl: process.env.PUBLIC_SUPABASE_URL || '', anonKey: process.env.PUBLIC_SUPABASE_ANON_KEY || '', schema: process.env.PUBLIC_SUPABASE_SCHEMA || '' })};\n`);

  const layout = readFileSync(join(SRC, 'partials/layout.html'), 'utf8');
  const header = readFileSync(join(SRC, 'partials/header.html'), 'utf8');
  const footer = readFileSync(join(SRC, 'partials/footer.html'), 'utf8');
  const cert = readFileSync(join(SRC, 'partials/cert.html'), 'utf8');
  const calendar = calendario(JSON.parse(readFileSync(join(SRC, 'data/calendario.json'), 'utf8')));
  const pages = [
    ...readdirSync(SRC).filter((f) => f.endsWith('.html')).map((f) => [f, '', readFileSync(join(SRC, f), 'utf8')]),
    ...['legal', 'ayuda', 'demo'].flatMap((d) => readdirSync(join(SRC, d)).filter((f) => f.endsWith('.html')).map((f) => [d + '/' + f, '../', readFileSync(join(SRC, d, f), 'utf8')])),
    ...pub.map((c) => [`cursos/${c.slug}.html`, '../', detalle(c, '../', pub.filter((o) => o.slug !== c.slug).slice(0, 3))])
  ];
  for (const [file, root, raw] of pages) {
    const p = parse(raw);
    const vars = {
      content: p.body, header, footer, title: esc(p.title), description: esc(p.description), robots: esc(p.robots),
      featured: pub.filter((c) => c.featured).map((c) => card(c, root, false)).join(''),
      hero_cards: pub.filter((c) => c.featured).slice(0, 3).map((c) => card(c, root, false, true)).join(''),
      cert, calendar, catalog: pub.map((c) => card(c, root, true)).join('')
    };
    let html = layout;
    for (const k of ['header', 'footer', 'content']) html = html.replace(`{{${k}}}`, () => vars[k]);
    for (const k of Object.keys(vars)) html = html.split(`{{${k}}}`).join(vars[k]);
    html = html.replace(/\{\{glyph:([a-z]+)\}\}/g, (_, n) => glyph(n));
    html = html.replace(/\{\{cover:([a-z0-9-]+)\}\}/g, (_, s) => { const c = courses.find((x) => x.slug === s); if (!c) throw new Error('Curso sin miniatura: ' + s); return coverHtml(c); });
    html = html.split('{{root}}').join(root);
    writeFileSync(join(DIST, file), html);
  }
  return pages.map(([f]) => f);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) console.log('Generadas', build().length, 'paginas en dist/');
