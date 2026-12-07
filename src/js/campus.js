// Campus autenticado. Todo el DOM se construye con textContent (DEVAI Art. 12). Los permisos los aplica el servidor (RLS).
import config from './config.js';
import { createClient } from './supabase-lite.js';
import { ruta, progreso, siguiente, num, resumenNota } from './campus-core.js';
import { vistaExamen, salirDelExamen } from './campus-examen.js';
import { vistaInstructor } from './campus-instructor.js';
import { vistaAdmin } from './campus-admin.js';
import { vistaCuenta } from './campus-cuenta.js';
import { pintaBloque } from './campus-bloques.js';
import { vistaLaboratorio } from './campus-laboratorio.js';
import { panelSoporte, panelCisco } from './campus-soporte.js';
import { contextoBloques } from './campus-bloques.js';

const $ = (s) => document.querySelector(s);
function el(tag, props = {}, ...hijos) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) if (v != null && v !== false) { if (k === 'class') e.className = v; else if (k === 'text') e.textContent = v; else e.setAttribute(k, v === true ? '' : v); }
  e.append(...hijos.filter((h) => h != null));
  return e;
}
const p = (text, cls) => el('p', { text, class: cls });
const enlace = (text, href, cls = 'btn sm') => el('a', { text, href, class: cls });
function boton(text, alPulsar, cls = 'btn sm') { const b = el('button', { type: 'button', text, class: cls }); b.addEventListener('click', () => accion(b, alPulsar)); return b; }
const estado = $('#c-estado'), vista = $('#c-vista');
const aviso = (t, error = false) => { estado.textContent = t; estado.className = 'res ' + (error ? 'falta' : 'ok'); };
const fecha = (s) => new Date(s).toLocaleDateString('es-ES', { day: 'numeric', month: 'long', year: 'numeric' });
let client, yo, turno = 0, ultima = '', vinculado = false;   // vinculado: PlacetaID unido a la cuenta (solo entonces se habla de PostBeca)

// Mensajes del servidor: solo se muestran los de reglas de negocio (400); el resto, genericos.
const explica = (e) => (e.status === 401 ? 'La sesión ha caducado. Vuelve a entrar.' : e.status === 400 && e.message ? e.message : 'No se pudo completar la operación. Inténtalo de nuevo.');
async function accion(b, fn) {
  b.disabled = true; b.setAttribute('aria-busy', 'true'); aviso('');
  try { await fn(); } catch (e) { aviso(explica(e), true); } finally { b.disabled = false; b.removeAttribute('aria-busy'); }
}
// Pantalla de carga completa (entrada al campus y salidas a otros servicios). Sin texto, se oculta.
function carga(texto) {
  $('#c-carga').hidden = !texto;
  if (texto) $('#c-carga-texto').textContent = texto;
}
const LENTAS = { admin: 'Consultando…', cuenta: 'Consultando tu PostBeca…', curso: 'Abriendo el curso…', examen: 'Preparando el examen…' };
const cargando = (v) => el('div', { class: 'cargando', role: 'status' }, el('p', {}, el('span', { class: 'giro', 'aria-hidden': 'true' }), el('span', { text: LENTAS[v] || 'Cargando…' })),
  ...[1, 2, 3].map(() => el('span', { class: 'hueco', 'aria-hidden': 'true' })));

// Pone al dia la PostBeca tras avanzar; los importes los calcula el servidor. Si falla, lo repasa la tarea diaria.
// Envia los correos en cola (avisos, notas...). La tarea diaria recoge lo que falle.
const correo = () => client.api('cron/email', {}).catch(() => {});
const liquida = () => client.api('postbecas', { accion: 'sincronizar' }).catch(() => {}).then(correo);
async function matriculas() {
  const q = (extra) => client.select('enrollments', `user_id=eq.${yo.id}&status=in.(active,completed)&select=id,status,course_id,courses(id,slug,title,summary,modality,audience${extra})&order=created_at.desc`);
  return q(',convocatoria').catch(() => q(''));   // sin 0028 no hay convocatorias
}
async function datosCurso(id) {
  const [acts, prog] = await Promise.all([
    client.select('activities', `course_id=eq.${id}&select=id,module_id,position,kind,title,content,required,graded&order=position`),
    client.select('activity_progress', `user_id=eq.${yo.id}&select=activity_id,score`)
  ]);
  return { acts, hechas: new Map(prog.map((x) => [x.activity_id, x.score])) };
}
const barra = (g) => el('progress', { class: 'pg ancha', value: g.hechas, max: g.total || 1, 'aria-label': `Progreso: ${g.hechas} de ${g.total} unidades` });

const MODALIDAD = { open: ['Gratis', 'tag'], cisco: ['Cisco NetAcademy', 'tag cisco'], convenio: ['Con tu centro', 'tag conv'] };
// Exclusivos de Placeta Joven: logotipo, gratuitos y con Postbeca (las Placetas las asigna la administracion segun presupuesto; aun no automatizado).
const marcaJoven = () => el('p', { class: 'marca-pj' }, el('img', { src: 'img/placeta-joven.png', alt: 'Placeta Joven', width: '46', height: '22' }), el('span', { text: vinculado ? 'Gratis con Placeta Joven y con PostBeca' : 'Gratis con Placeta Joven' }));
// Cursos con fondo (de cualquier tipo) y su maximo.
// Sin PlacetaID vinculado no se muestran importes ni condiciones de PostBeca: solo esta invitacion y el aviso legal.
const invitaPlacetas = (texto = 'Si te unes con tu PlacetaID, podrías ganar Placetas al superar cursos como este.') => el('aside', { class: 'invita-pz', 'aria-label': 'Placetas' },
  el('p', { class: 'invita-t', text: '¿Formas parte de Grupo de La Placeta?' }), el('p', { text: texto }),
  el('p', {}, el('a', { class: 'btn main sm', href: '#cuenta', text: 'Vincular mi PlacetaID' })),
  el('p', { class: 'legal-pz' }, el('span', { text: 'Sujeto a presupuesto y a las bases de la PostBeca: aprobar no garantiza el abono. ' }), el('a', { href: 'legal/condiciones.html#postbeca', text: 'Condiciones de uso, apartado 4' })));
const cursosConBeca = async () => new Map((await client.rpc('postbeca_courses').catch(() => []) || []).map((x) => [x.course_id, Number(x.maximo)]));
function tarjeta(c, ...cuerpo) {
  const joven = c?.audience === 'placeta_joven';
  // Un curso propio con Cisco opcional (convocatoria) no es un curso de Cisco: se etiqueta como tal.
  const [texto, cls] = c?.modality === 'cisco' && c?.convocatoria ? ['Incluye Cisco', 'tag cisco'] : MODALIDAD[c?.modality] || ['Curso', 'tag'];
  const portada = /^[a-z0-9-]{3,80}$/.test(c?.slug || '') ? el('img', { src: `covers/${c.slug}.svg`, alt: '', class: 'portada', loading: 'lazy' }) : null;
  // Una convocatoria nueva (slug-codigo) sin portada propia usa la de su curso base.
  if (portada && c.convocatoria) portada.addEventListener('error', () => { const base = c.slug.slice(0, -(String(c.convocatoria).length + 1)); if (!portada.src.endsWith(`/${base}.svg`)) portada.src = `covers/${base}.svg`; }, { once: true });
  portada?.addEventListener('error', () => portada.remove());
  return el('article', { class: 'tarjeta' }, portada, el('div', { class: 'tb' }, joven ? marcaJoven() : el('span', { class: cls, text: texto }), el('h3', { text: c?.title || 'Curso' }), ...cuerpo));
}
const TITULOS = { catalogo: 'Añadir curso', calendario: 'Calendario', avisos: 'Avisos', certificados: 'Certificados', instructor: 'Instructor', admin: 'Administración', cuenta: 'PlacetaID y PostBeca', curso: 'Curso', examen: 'Examen final' };
// Titulo de la pagina y opcion activa del menu.
function situa(v) {
  $('#c-titulo').textContent = TITULOS[v] || `Hola, ${String(yo.name || '').trim().split(/\s+/)[0] || 'de nuevo'}`;
  const activa = v === 'curso' || v === 'examen' ? 'inicio' : v;
  for (const a of document.querySelectorAll('.side nav a')) { if (a.getAttribute('href') === `#${activa}`) a.setAttribute('aria-current', 'page'); else a.removeAttribute('aria-current'); }
}
// En movil cada fila se lee como una ficha: cada celda lleva el nombre de su columna.
function etiqueta(caja) {
  for (const t of caja.querySelectorAll('table')) {
    const [cab, ...filas] = t.querySelectorAll('tr');
    for (const f of filas) [...f.children].forEach((c, i) => { c.dataset.label = cab.children[i]?.textContent || ''; });
  }
}
const TEXTO_NOVEDADES = 'Si aceptas, te enviaremos por correo los cursos nuevos y promociones de PlacetaEDU. Puedes darte de baja cuando quieras. Si tienes menos de 14 años, necesitas el permiso de tu padre, madre o tutor.';
// Pregunta una sola vez a quien todavia no ha decidido. Aceptar y rechazar tienen el mismo peso.
async function preguntaNovedades() {
  const [perfil] = await client.select('profiles', `id=eq.${yo.id}&select=email_news_at`).catch(() => []);   // sin la actualizacion de la base no se pregunta
  if (!perfil || perfil.email_news_at !== null) return null;
  const responde = (texto, activo) => boton(texto, async () => { await client.rpc('set_my_email_news', { activo }); await pinta(); aviso(activo ? 'Recibirás las novedades por correo.' : 'No recibirás novedades.'); });
  return el('section', { class: 'panel', 'aria-label': 'Novedades por correo' }, el('h3', { text: '¿Quieres recibir novedades por correo?' }), p(TEXTO_NOVEDADES),
    p('Es opcional. Puedes cambiarlo en «Avisos».', 'mut'), el('p', { class: 'fila-q' }, responde('Sí, quiero recibirlas', true), responde('No, gracias', false)), enlace('Política de privacidad', 'legal/privacidad.html', 'mut'));
}
const ayudas = () => ({ client, yo, el, p, enlace, boton, accion, aviso, repinta: pinta });
const VISTAS = {
  examen: (caja, r) => vistaExamen(caja, r.curso, ayudas()),
  instructor: (caja) => vistaInstructor(caja, ayudas()),
  admin: (caja) => vistaAdmin(caja, ayudas()),
  cuenta: (caja) => vistaCuenta(caja, { ...ayudas(), invitaPlacetas }),
  async inicio(caja) {
    const pregunta = await preguntaNovedades();
    if (pregunta) caja.append(pregunta);
    const ms = await matriculas(), carrusel = el('div', { class: 'carrusel', tabindex: '0', role: 'region', 'aria-label': 'Mis cursos' });
    caja.append(el('h2', { class: 'h2c', text: 'Mis cursos' }));
    if (!ms.length) caja.append(p('Todavía no estás en ningún curso.'));
    for (const m of ms) {
      const d = await datosCurso(m.course_id), g = progreso(d.acts, d.hechas);
      carrusel.append(tarjeta(m.courses, barra(g), p(`${g.hechas} de ${g.total} unidades (${g.pct} %)`, 'mut'), enlace(g.hechas ? 'Continuar' : 'Empezar', `#curso/${m.course_id}`, 'btn main sm')));
    }
    carrusel.append(el('a', { class: 'tarjeta mas-card anadir', href: '#catalogo' }, el('span', { class: 'mas', 'aria-hidden': 'true', text: '+' }), el('span', { text: ms.length ? 'Añadir un curso' : 'Elegir un curso' })));
    caja.append(carrusel);
  },
  async catalogo(caja) {
    const [cursos, ms, becas] = await Promise.all([client.select('courses', 'status=eq.published&select=id,slug,title,summary,modality,audience,hours,convocatoria,max_seats,inscripcion_hasta,postbeca_prevista&order=title')
      .catch(() => client.select('courses', 'status=eq.published&select=id,slug,title,summary,modality,audience,hours&order=title')), matriculas(), cursosConBeca()]);   // sin 0028: sin convocatorias
    const mios = new Set(ms.map((m) => m.course_id));
    const cod = el('input', { id: 'codigo', autocomplete: 'off', maxlength: '40' });
    caja.append(el('div', { class: 'panel' }, el('h2', { text: 'Unirme con un código' }), el('label', { for: 'codigo', text: 'Código de inscripción de tu centro' }),
      el('div', { class: 'code' }, cod, boton('Unirme', async () => {
        const id = await client.rpc('redeem_enrollment_code', { code: cod.value });
        if (id) liquida();   // PostBeca: apunta la plaza al momento
        aviso(id ? 'Ya estás en el curso.' : 'Ya estabas inscrito en ese curso.'); location.hash = 'inicio';
      }, 'btn main sm'))), el('h2', { class: 'h2c', text: 'Cursos abiertos' }));
    const rejilla = el('div', { class: 'rejilla' });
    // El curso de la direccion (?curso=slug) aparece primero.
    const pedido = new URLSearchParams(location.search).get('curso');
    // El curso pedido o sus convocatorias (slug-codigo) van primero.
    const es = (c) => !!pedido && (c.slug === pedido || c.slug.startsWith(`${pedido}-`));
    const abiertos = cursos.filter((c) => c.modality === 'open' || (c.modality === 'cisco' && c.convocatoria)).sort((a, b) => es(b) - es(a));   // las convocatorias con Cisco incluido admiten alta directa
    const plazas = new Map(await Promise.all(abiertos.filter((c) => c.max_seats).map(async (c) => [c.id, await client.rpc('course_seats', { cid: c.id }).catch(() => null)])));
    for (const c of abiertos) {
      const max = becas.get(c.id) || (c.postbeca_prevista ? Number(c.postbeca_prevista) + (c.modality === 'cisco' ? 200 : 0) : 0), pl = plazas.get(c.id);   // Cisco incluido: 200 Pz mas
      const cerrada = c.inscripcion_hasta && Date.parse(c.inscripcion_hasta) < Date.now(), llena = pl && pl.libres <= 0;
      const datos = [`${c.hours} h orientativas`, max && vinculado ? `PostBeca de hasta ${max} Pz` : '', pl ? `${pl.libres} de ${pl.max} plazas libres` : '',
        c.inscripcion_hasta && !cerrada ? `inscripción hasta el ${fecha(c.inscripcion_hasta)}` : ''].filter(Boolean).join(' · ');
      rejilla.append(tarjeta(c, p(c.summary), p(datos, 'mut'),
        mios.has(c.id) ? enlace('Entrar', `#curso/${c.id}`)
          : cerrada ? p('Inscripción cerrada', 'chip') : llena ? p('Convocatoria completa', 'chip')
          : boton('Apuntarme', async () => { await client.rpc('enroll_open_course', { cid: c.id }); liquida(); location.hash = `curso/${c.id}`; }, 'btn main sm')));
    }
    caja.append(rejilla);
    // Cursos por convenio (por ejemplo, formacion de la administracion): se ven aqui, pero solo se entra con codigo de inscripcion.
    const convenio = cursos.filter((c) => c.modality === 'convenio' && c.convocatoria);
    if (convenio.length) {
      const rc = el('div', { class: 'rejilla' });
      for (const c of convenio) {
        const datos = [`${c.hours} h orientativas`, c.max_seats ? `${c.max_seats} plazas` : '', c.postbeca_prevista && vinculado ? `PostBeca de hasta ${Number(c.postbeca_prevista)} Pz` : ''].filter(Boolean).join(' · ');
        rc.append(tarjeta(c, p(c.summary), p(datos, 'mut'), mios.has(c.id) ? enlace('Entrar', `#curso/${c.id}`) : p('Solo con código de inscripción: escríbelo arriba.', 'chip')));
      }
      caja.append(el('h2', { class: 'h2c', text: 'Cursos con código de inscripción' }), rc);
    }
    if (!vinculado && abiertos.some((c) => becas.get(c.id) || c.postbeca_prevista)) caja.append(invitaPlacetas());
    if (!abiertos.length) caja.append(p('Ahora mismo no hay cursos abiertos.'));
  },
  async curso(caja, r) {
    const m = (await matriculas()).find((x) => x.course_id === r.curso);
    if (!m) { caja.append(p('No estás inscrito en este curso.'), enlace('Ver cursos', '#catalogo')); return; }
    const d = await datosCurso(r.curso), g = progreso(d.acts, d.hechas);
    const a = d.acts.find((x) => x.id === r.actividad) || siguiente(d.acts, d.hechas);
    const [[notas], [cert]] = await Promise.all([client.rpc('course_grade', { eid: m.id }),
      client.select('certificates', `enrollment_id=eq.${m.id}&select=verification_code,issued_at,revoked_at`).catch(() => [])]);
    const cerrado = !!cert && !cert.revoked_at;   // con el certificado vigente el curso queda en solo lectura
    // Se fija la unidad abierta en la direccion: al completarla no se salta sola a la siguiente.
    if (a && r.actividad !== a.id) history.replaceState(null, '', `#curso/${r.curso}/${a.id}`);
    const raiz = el('div', { class: 'curso-real' });
    caja.append(raiz);
    raiz.append(el('div', { class: 'curso-cab' }, el('h2', { text: m.courses?.title || 'Curso' }), barra(g), p(`${g.hechas} de ${g.total} unidades (${g.pct} %)`, 'mut'), p(resumenNota(notas), 'nota-c')));
    if (cerrado) raiz.append(el('section', { class: 'panel curso-cerrado', 'aria-labelledby': 'cc-t' }, el('h3', { id: 'cc-t', text: '¡Curso superado! Tu certificado ya está emitido' }),
      p(`Código ${cert.verification_code}, del ${fecha(cert.issued_at)}. También te lo hemos enviado por correo.`),
      el('p', { class: 'acciones' }, enlace('Ver mis certificados', '#certificados', 'btn main sm'), enlace('Comprobar el certificado', `verificar.html?codigo=${encodeURIComponent(cert.verification_code)}`, 'btn sm')),
      p('El curso queda en solo lectura: puedes repasar todo el contenido, pero ya no se entregan cuestionarios, laboratorios ni el examen. Soporte sigue disponible.', 'mut')));
    else if (notas?.passed) raiz.append(p('Has superado el curso. Tu certificado se está emitiendo: aparecerá aquí y en tu correo en unos minutos.', 'aviso'));
    const maxBeca = (await cursosConBeca()).get(r.curso);
    if (m.courses?.audience === 'placeta_joven') raiz.append(marcaJoven(), p(`Curso exclusivo y gratuito de Placeta Joven, la plataforma de aprendizaje y apoyo indie impulsada por Grupo de La Placeta.${vinculado ? ' PostBeca: al superarlo correctamente puedes recibir Placetas, que asigna la administración según presupuesto. Se cobra solo en tu cuenta Joven.' : ''}`, 'mut'));
    if (vinculado && maxBeca) raiz.append(p(`Este curso tiene PostBeca de hasta ${maxBeca} Pz según lo que apruebes y el presupuesto. Elige tu cuenta en «PlacetaID y PostBeca».`, 'mut'));
    // Fila de extras bajo el contenido: invitacion a Placetas, Cisco opcional y soporte (sin 0029, solo lo que exista).
    const extras = el('div', { class: 'curso-extras' });
    if (!vinculado && (maxBeca || m.courses?.audience === 'placeta_joven')) extras.append(invitaPlacetas('Vincula tu PlacetaID para saber si este curso te puede dar Placetas y en qué condiciones.'));
    await Promise.all([panelCisco(extras, m.id, { el, p, client, aviso, explica, vinculado, repinta: pinta }), panelSoporte(extras, r.curso, { el, p, client, yo, aviso, explica })]);
    if (!a) { raiz.append(p('El contenido de este curso todavía se está preparando.', 'aviso')); return; }
    const mods = await client.select('modules', `course_id=eq.${r.curso}&select=id,title&order=position`);
    const hecha = (x) => d.hechas.has(x.id);
    const TIPO = { theory: 'Teoría', video: 'Vídeo', image: 'Imágenes', lab: 'Laboratorio', quiz: 'Cuestionario' };
    const indice = el('nav', { class: 'indice-c', 'aria-label': 'Contenido del curso' }, el('h3', { text: 'Contenido' }));
    let modulo = '';
    for (const mod of mods) {
      const acts = d.acts.filter((x) => x.module_id === mod.id);
      if (acts.some((x) => x.id === a.id)) modulo = mod.title;
      indice.append(el('details', { class: 'modulo', open: acts.some((x) => x.id === a.id) || !acts.every(hecha) && mods.length < 4 }, el('summary', {}, el('span', { text: mod.title }), el('span', { class: 'cuenta', text: `${acts.filter(hecha).length}/${acts.length}` })),
        el('ol', {}, ...acts.map((x) => el('li', { class: [hecha(x) && 'hecho', x.id === a.id && 'actual'].filter(Boolean).join(' ') },
          el('a', { href: `#curso/${r.curso}/${x.id}`, 'aria-current': x.id === a.id ? 'page' : null }, el('span', { class: 'mk', 'aria-hidden': 'true' }),
            el('span', {}, el('b', { text: x.title }), el('small', { text: TIPO[x.kind] || '' }), hecha(x) ? el('span', { class: 'vh', text: ' (completada)' }) : null)))))));
    }
    const cuerpo = el('article', { class: 'panel unidad' }, el('p', { class: 'mut', text: [modulo, TIPO[a.kind]].filter(Boolean).join(' · ') }), el('h3', { class: 'ut', text: a.title }));
    const [examen] = await client.select('exams', `course_id=eq.${r.curso}&select=id`);
    if (examen) indice.append(enlace(cerrado ? 'Examen final (cerrado)' : 'Examen final', `#examen/${r.curso}`, cerrado ? 'btn sm examen-c' : 'btn main sm examen-c'));
    raiz.append(el('div', { class: 'curso-grid' }, indice, cuerpo));
    if (extras.childElementCount) raiz.append(extras);
    // Al cambiar de unidad se vuelve al principio; al repintar la misma (marcar como hecha) no se mueve la pantalla.
    const clave = `${r.curso}/${a.id}`;
    if (ultima && ultima !== clave) raiz.scrollIntoView({ block: 'start' });
    ultima = clave;
    const sig = d.acts[d.acts.indexOf(a) + 1];
    if (a.kind === 'quiz') await cuestionario(cuerpo, a, d, cerrado);
    else {
      for (const b of a.content?.bloques || []) cuerpo.append(pintaBloque(b));
      if (!a.content?.bloques?.length) cuerpo.append(p('El contenido de esta unidad todavía se está preparando.', 'aviso'));
      else if (a.content?.autocorreccion) {   // laboratorio corregido en el servidor: se puede volver a entregar para subir nota
        if (d.hechas.has(a.id)) cuerpo.append(p(cerrado ? `Laboratorio superado ✓ Nota: ${num(d.hechas.get(a.id) ?? 0)} sobre 100.` : 'Laboratorio superado ✓ Puedes volver a entregarlo para mejorar tu nota.', 'res ok'));
        vistaLaboratorio(cuerpo, a, { el, p, client, yo, soloLectura: cerrado, alTerminar: async () => { liquida(); await pinta(); } });
      }
      else if (d.hechas.has(a.id)) cuerpo.append(p('Unidad completada ✓', 'res ok'));
      else if (a.graded) cuerpo.append(p('Esta actividad la califica tu instructor.', 'mut'));
      else if (cerrado) cuerpo.append(p('Curso en solo lectura.', 'mut'));
      else cuerpo.append(boton('Marcar como hecha', async () => { await client.insert('activity_progress', { user_id: yo.id, activity_id: a.id }); liquida(); await pinta(); }, 'btn main sm'));
    }
    const ant = d.acts[d.acts.indexOf(a) - 1];
    if (ant || sig) cuerpo.append(el('p', { class: 'paso' }, ant ? enlace('← Anterior', `#curso/${r.curso}/${ant.id}`) : null, sig ? enlace('Siguiente →', `#curso/${r.curso}/${sig.id}`, 'btn main sm sig') : null));
  },
  async calendario(caja) {
    const es = await client.select('my_calendar', 'select=course_id,course_title,title,at,kind&order=at');
    const tipos = { entrega: 'Entrega', cierre: 'Cierra', examen: 'Examen' };
    caja.append(el('h2', { text: 'Calendario' }));
    const proximos = es.filter((e) => Date.parse(e.at) >= Date.now());
    if (!proximos.length) caja.append(p('No tienes plazos próximos.'));
    if (proximos.length) caja.append(el('ul', { class: 'notifs' }, ...proximos.map((e) => el('li', { class: 'notif info' }, el('span', { class: 'chip info', text: tipos[e.kind] || 'Plazo' }),
      el('div', {}, el('b', { text: e.title }), p(`${e.course_title} · ${new Date(e.at).toLocaleString('es-ES', { dateStyle: 'long', timeStyle: 'short' })}`, 'mut'), enlace('Ir al curso', `#curso/${e.course_id}`))))));
  },
  async avisos(caja) {
    const ns = await client.select('notifications', 'select=id,title,body,read_at,created_at&order=created_at.desc&limit=50');
    caja.append(el('h2', { text: 'Avisos' }));
    const quiere = await client.rpc('my_email_news').catch(() => null);   // null: falta la actualizacion de la base
    if (quiere !== null) caja.append(el('div', { class: 'panel' }, el('h3', { text: 'Novedades por correo' }),
      p(quiere ? 'Recibes novedades de cursos y promociones de PlacetaEDU.' : `No recibes novedades. ${TEXTO_NOVEDADES}`),
      p('Los avisos de tus cursos (matrículas, notas, certificados y PostBeca) se envían siempre.', 'mut'),
      boton(quiere ? 'Dejar de recibir novedades' : 'Quiero recibir novedades', async () => { await client.rpc('set_my_email_news', { activo: !quiere }); await pinta(); })));
    const leidos = ns.filter((n) => n.read_at);
    if (leidos.length) caja.append(boton('Quitar los leídos', async () => {
      if (!window.confirm('¿Quitar del historial todos los avisos leídos? No se puede deshacer.')) return;
      await client.delete('notifications', `user_id=eq.${yo.id}&read_at=not.is.null`); await pinta();
    }));
    if (!ns.length) caja.append(p('No tienes avisos.'));
    if (ns.length) caja.append(el('ul', { class: 'notifs' }, ...ns.map((n) => el('li', { class: n.read_at ? 'notif' : 'notif nueva' }, el('div', {}, el('b', { text: n.title }), p(n.body), p(fecha(n.created_at), 'mut'),
      n.read_at ? null : boton('Marcar como leído', async () => { await client.update('notifications', `id=eq.${n.id}`, { read_at: new Date().toISOString() }); await pinta(); }),
      boton('Quitar', async () => { await client.delete('notifications', `id=eq.${n.id}`); await pinta(); }))))));
  },
  async certificados(caja) {
    const cs = await client.select('certificates', `user_id=eq.${yo.id}&select=verification_code,issued_at,revoked_at,courses(title)&order=issued_at.desc`);
    caja.append(el('h2', { text: 'Mis certificados' }));
    if (!cs.length) caja.append(p('Todavía no tienes certificados. Aparecerán aquí cuando se emitan.'));
    if (cs.length) caja.append(el('div', { class: 'panel' }, el('table', { class: 't' },
      el('tr', {}, ...['Curso', 'Fecha', 'Código', 'Estado', 'Comprobar'].map((t) => el('th', { scope: 'col', text: t }))),
      ...cs.map((c) => el('tr', {}, el('td', { text: c.courses?.title || 'Curso' }), el('td', { text: fecha(c.issued_at) }), el('td', { text: c.verification_code }),
        el('td', {}, el('span', { class: c.revoked_at ? 'estado mal' : 'estado ok', text: c.revoked_at ? 'Revocado' : 'Emitido' })),
        el('td', {}, enlace('Verificar', `verificar.html?codigo=${encodeURIComponent(c.verification_code)}`, 'btn sm')))))));
  }
};

async function cuestionario(caja, a, d, cerrado = false) {
  if (d.hechas.has(a.id)) caja.append(p(`Aprobado. Tu mejor nota: ${num(d.hechas.get(a.id) ?? 0)} sobre 100.${cerrado ? '' : ' Puedes repetirlo.'}`, 'res ok'));
  if (cerrado) caja.append(p('Cuestionario cerrado: ya tienes el certificado. Puedes leer las preguntas para repasar.', 'mut'));
  const preguntas = await client.rpc('quiz_get', { aid: a.id });
  if (!preguntas.length) { caja.append(p('El cuestionario todavía se está preparando.', 'aviso')); return; }
  const campos = preguntas.map((q, i) => el('fieldset', {}, el('legend', { text: `${i + 1}. ${q.prompt}` }),
    ...q.options.map((o) => el('label', { class: 'op' }, el('input', { type: 'radio', name: q.question_id, value: o.id, required: true }), el('span', { text: o.text }))), el('p', { class: 'fb', hidden: true })));
  const enviar = el('button', { type: 'submit', class: 'btn main sm', text: 'Comprobar' }), res = el('p', { class: 'res', role: 'status' });
  if (cerrado) { campos.forEach((c) => { c.disabled = true; }); caja.append(el('form', { class: 'solo-lectura' }, ...campos)); return; }
  const form = el('form', {}, ...campos, el('p', {}, enviar), res);
  form.addEventListener('submit', (e) => {
    e.preventDefault();
    accion(enviar, async () => {
      const respuestas = Object.fromEntries(new FormData(form));
      const r = await client.rpc('quiz_submit', { aid: a.id, answers: respuestas });
      r.results.forEach((x) => {
        const i = preguntas.findIndex((q) => q.question_id === x.question_id), fb = campos[i].querySelector('.fb');
        fb.hidden = false; fb.textContent = (x.correct ? '✓ Correcta. ' : '✗ Incorrecta. ') + (x.explanation || 'Repasa la unidad.');
        campos[i].disabled = true;
      });
      res.className = 'res ' + (r.passed ? 'ok' : 'falta');
      res.textContent = `Tu nota: ${num(r.score)} sobre 100 (mínimo ${num(r.minimum)}). ${r.passed ? 'Aprobado: unidad completada.' : `Te quedan ${r.attempts_left} intentos hoy.`}`;
      enviar.hidden = true;
      if (r.passed) liquida();
      res.after(r.passed ? boton('Actualizar progreso', pinta) : boton('Repetir', pinta));
    });
  });
  caja.append(form);
}

const PLACETAID = { ok: ['PlacetaID vinculado.'], sin_vincular: ['Ese PlacetaID aún no está vinculado: entra con Google y vincúlalo en «PostBeca».', true], sin_dip: ['Tu PlacetaID no tiene DIP.', true],
  otro_dip: ['Esta cuenta ya está vinculada a otro DIP.', true], dip_en_uso: ['Ese DIP ya está vinculado a otra cuenta.', true], sin_sesion: ['Entra primero con Google para vincular PlacetaID.', true],
  rechazado: ['PlacetaID no ha admitido este acceso.', true], no_configurado: ['PlacetaID aún no está configurado.', true], fallo: ['No se pudo completar el acceso con PlacetaID.', true],
  ...Object.fromEntries(Object.entries({ sin_cookie: 'este navegador no conserva el inicio (empieza desde edu.laplaceta.org y termina en 10 minutos)', sin_state: 'PlacetaID no ha devuelto el código «state»',
    otro_state: 'el código «state» devuelto no coincide', sin_codigo: 'PlacetaID no ha devuelto el código de acceso', codigo_raro: 'PlacetaID ha devuelto un código con un formato inesperado',
    clave: 'PlacetaID no reconoce la clave de la aplicación', caducado: 'el código ha caducado o ya se había usado; vuelve a intentarlo',
    sin_comprobar: 'no se ha podido comprobar el acceso con el servidor de PlacetaID', sin_guardar: 'no se ha podido guardar el vínculo' })
    .map(([k, t]) => [k, [`No se pudo completar el acceso con PlacetaID: ${t}.`, true]])) };
function avisaPlacetaId() {
  const m = PLACETAID[new URLSearchParams(location.search).get('placetaid')];
  if (m) aviso(...m);
  if (location.search.includes('placetaid=')) history.replaceState(null, '', location.pathname + location.hash);   // no repetir el aviso al recargar
}
async function pinta() {
  salirDelExamen();
  const r = ruta(location.hash), mio = ++turno, caja = el('div', { class: 'pm' });
  situa(r.vista);
  vista.replaceChildren(cargando(r.vista));
  try {
    await VISTAS[r.vista](caja, r);
    if (mio === turno) { etiqueta(caja); vista.replaceChildren(caja); }
  } catch (e) {
    if (mio === turno) { vista.replaceChildren(boton('Reintentar', pinta)); aviso(explica(e), true); }
  }
}

// Muestra el formulario de registro y espera a que el servidor lo acepte.
function pideRegistro() {
  const caja = $('#c-registro'), form = $('#f-registro');
  caja.hidden = false;
  return new Promise((listo) => form.addEventListener('submit', (e) => {
    e.preventDefault();
    const d = new FormData(form);
    accion(form.querySelector('[type=submit]'), async () => {
      await client.rpc('complete_registration', { nombre: d.get('nombre'), apellidos: d.get('apellidos'), nacimiento: d.get('nacimiento'), acepta: d.get('acepta') === 'on' });
      // Si falla (falta la actualizacion de la base), el campus volvera a preguntarlo.
      await client.rpc('set_my_email_news', { activo: d.get('novedades') === 'on' }).catch(() => {});
      caja.hidden = true; listo();
    });
  }));
}

// Pulsacion mantenida (solo en la app). Devuelve una funcion que dice si el ultimo toque ya se uso para esto.
function mantenido(boton, ms, accionLarga) {
  let espera, hecho = false;
  if (!/PlacetaEDUApp\//.test(navigator.userAgent)) return () => false;
  const suelta = () => clearTimeout(espera);
  boton.addEventListener('pointerdown', () => { suelta(); hecho = false; espera = setTimeout(() => { hecho = true; accionLarga(); }, ms); });
  for (const t of ['pointerup', 'pointercancel', 'pointerleave']) boton.addEventListener(t, suelta);
  boton.addEventListener('contextmenu', (e) => e.preventDefault());
  return () => hecho;
}

async function arranca() {
  if (!config.supabaseUrl || !config.anonKey) { $('#c-sin-servicio').hidden = false; return; }
  client = createClient({ url: config.supabaseUrl, anonKey: config.anonKey, schema: config.schema });
  const q = new URLSearchParams(location.search), pedido = q.get('curso'), inicio = location.pathname;
  const curso = pedido && /^[a-z0-9-]{3,80}$/.test(pedido) ? pedido : null;
  $('#login-google').addEventListener('click', () => { carga('Abriendo Google…'); location.assign(`/api/auth/google${curso ? `?curso=${curso}` : ''}`); });
  const pid = $('#login-placetaid'), revisado = mantenido(pid, 10000, async () => {   // revision de Google Play, solo en la app
    carga('Entrando…');
    const r = await fetch('/api/auth/sesion?revision=1', { method: 'POST', credentials: 'same-origin' }).catch(() => null);
    if (r?.ok) location.reload(); else { carga(); aviso('Este acceso no está disponible.', true); }
  });
  pid.addEventListener('click', () => { if (revisado()) return; carga('Abriendo PlacetaID…'); location.assign('/api/auth/placetaid'); });
  window.addEventListener('pageshow', (e) => { if (e.persisted) carga(); });   // al volver con «atrás» no se queda tapado
  for (const b of [$('#cerrar-sesion'), $('#r-salir')]) b.addEventListener('click', () => accion(b, async () => { await client.cierra(); location.assign(inicio); }));
  const falloAcceso = q.get('error') === 'acceso', paso = q.get('paso');
  const codigo = ['inicio', 'google', 'identidad', 'base'].includes(paso) ? ` (código: ${paso})` : '';
  if (falloAcceso) history.replaceState(null, '', inicio + location.hash);
  let s;
  try { s = await client.sesion(); } catch { $('#c-acceso').hidden = false; aviso('No se pudo comprobar tu sesión. Inténtalo de nuevo.', true); return; }
  if (!s) { $('#c-acceso').hidden = false; if (falloAcceso) aviso(`No se pudo completar el acceso. Inténtalo de nuevo.${codigo}`, true); return; }
  yo = s.user;
  if (curso && !location.hash) history.replaceState(null, '', `${inicio}?curso=${curso}#catalogo`);
  let registro;
  try { [registro] = await client.select('registrations', `user_id=eq.${yo.id}&select=user_id`); } catch (e) { aviso(explica(e), true); return; }
  if (!registro) { carga(); await pideRegistro(); carga('Preparando tu campus…'); }
  // Con sesion: el titulo y los avisos pasan a la columna principal del campus.
  $('#c-principal').prepend($('#c-titulo'), $('#c-estado'));
  $('#c-cabecera').hidden = true; document.querySelector('.c-fuera').hidden = true;
  const nombre = (await client.select('profiles', `id=eq.${yo.id}&select=display_name`).catch(() => []))[0]?.display_name || yo.name || yo.email || '';
  yo = { ...yo, name: nombre };
  $('#c-nombre').textContent = nombre; $('#c-inicial').textContent = nombre.split(/\s+/).slice(0, 2).map((x) => x.charAt(0).toUpperCase()).join('');
  $('#c-app').hidden = false;
  carga();
  document.body.classList.add('en-campus');   // en movil se ve como una app: sin cabecera ni pie del sitio
  const mas = $('#nav-mas'), abre = (si) => { $('.side').classList.toggle('abierto', si); mas.setAttribute('aria-expanded', String(si)); };
  mas.addEventListener('click', () => abre(mas.getAttribute('aria-expanded') !== 'true'));
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape') abre(false); });
  window.addEventListener('hashchange', () => { abre(false); window.scrollTo(0, 0); aviso(''); pinta().then(() => $('#c-titulo').focus()); });
  const [roles, enlace] = await Promise.all([client.select('user_roles', `user_id=eq.${yo.id}&select=role`).catch(() => []), client.rpc('my_placetaid').catch(() => [])]);
  vinculado = Boolean(enlace?.[0]?.vinculado);
  contextoBloques({ placetaid: vinculado });
  TITULOS.cuenta = vinculado ? 'PlacetaID y PostBeca' : 'PlacetaID';
  const navCuenta = $('a[href="#cuenta"]'); if (navCuenta?.lastChild?.nodeType === 3) navCuenta.lastChild.textContent = vinculado ? 'PostBeca' : 'PlacetaID';
  $('#nav-instructor').hidden = !roles.some((x) => x.role === 'instructor');
  if (!$('#nav-instructor').hidden) $('#c-rol').textContent = 'Instructor';
  if (roles.some((x) => x.role === 'admin')) { $('#nav-admin').hidden = false; $('#c-rol').textContent = 'Administración'; }
  await pinta();
  avisaPlacetaId();
  correo();
}
if (config.supabaseUrl && config.anonKey) carga('Entrando en tu campus…');
arranca().catch((e) => aviso(explica(e), true)).finally(() => { carga(); if ($('#c-app').hidden) avisaPlacetaId(); });
