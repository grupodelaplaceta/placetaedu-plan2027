// Campus autenticado. Todo el DOM se construye con textContent (DEVAI Art. 12). Los permisos los aplica el servidor (RLS).
import config from './config.js';
import { createClient } from './supabase-lite.js';
import { ruta, progreso, siguiente, num, resumenNota } from './campus-core.js';
import { vistaExamen, salirDelExamen } from './campus-examen.js';
import { vistaInstructor } from './campus-instructor.js';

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
let client, yo, turno = 0;

// Mensajes del servidor: solo se muestran los de reglas de negocio (400); el resto, genericos.
const explica = (e) => (e.status === 401 ? 'La sesión ha caducado. Vuelve a entrar.' : e.status === 400 && e.message ? e.message : 'No se pudo completar la operación. Inténtalo de nuevo.');
async function conSesion(fn) {
  if (client.session && client.session.expires_at - Date.now() < 60000) await client.renueva();
  return fn();
}
async function accion(b, fn) {
  b.disabled = true; aviso('');
  try { await conSesion(fn); } catch (e) { aviso(explica(e), true); } finally { b.disabled = false; }
}

async function matriculas() {
  return client.select('enrollments', `user_id=eq.${yo.id}&status=in.(active,completed)&select=id,status,course_id,courses(id,title,summary)&order=created_at.desc`);
}
async function datosCurso(id) {
  const [acts, prog] = await Promise.all([
    client.select('activities', `course_id=eq.${id}&select=id,module_id,position,kind,title,content,required,graded&order=position`),
    client.select('activity_progress', `user_id=eq.${yo.id}&select=activity_id,score`)
  ]);
  return { acts, hechas: new Map(prog.map((x) => [x.activity_id, x.score])) };
}
const barra = (g) => el('progress', { class: 'pg ancha', value: g.hechas, max: g.total || 1, 'aria-label': `Progreso: ${g.hechas} de ${g.total} unidades` });

const ayudas = () => ({ client, yo, el, p, enlace, boton, accion, aviso, repinta: pinta });
const VISTAS = {
  examen: (caja, r) => vistaExamen(caja, r.curso, ayudas()),
  instructor: (caja) => vistaInstructor(caja, ayudas()),
  async inicio(caja) {
    const ms = await matriculas();
    if (!ms.length) { caja.append(el('h2', { text: 'Mis cursos' }), p('Todavía no estás en ningún curso.'), enlace('Elegir un curso', '#catalogo', 'btn main')); return; }
    caja.append(el('h2', { text: 'Mis cursos' }));
    for (const m of ms) {
      const d = await datosCurso(m.course_id), g = progreso(d.acts, d.hechas);
      caja.append(el('article', { class: 'panel' }, el('h3', { text: m.courses?.title || 'Curso' }), barra(g), p(`${g.hechas} de ${g.total} unidades (${g.pct} %)`, 'mut'), enlace(g.hechas ? 'Continuar' : 'Empezar', `#curso/${m.course_id}`, 'btn main sm')));
    }
  },
  async catalogo(caja) {
    const [cursos, ms] = await Promise.all([client.select('courses', 'status=eq.published&select=id,slug,title,summary,modality,hours&order=title'), matriculas()]);
    const mios = new Set(ms.map((m) => m.course_id));
    const cod = el('input', { id: 'codigo', autocomplete: 'off', maxlength: '40' });
    caja.append(el('h2', { text: 'Unirme con un código' }), el('label', { for: 'codigo', text: 'Código de inscripción de tu centro' }),
      el('div', { class: 'code' }, cod, boton('Unirme', async () => {
        const id = await client.rpc('redeem_enrollment_code', { code: cod.value });
        aviso(id ? 'Ya estás en el curso.' : 'Ya estabas inscrito en ese curso.'); location.hash = 'inicio';
      }, 'btn main sm')), el('h2', { text: 'Cursos abiertos' }));
    // El curso de la direccion (?curso=slug) aparece primero.
    const pedido = new URLSearchParams(location.search).get('curso');
    const abiertos = cursos.filter((c) => c.modality === 'open').sort((a, b) => (b.slug === pedido) - (a.slug === pedido));
    for (const c of abiertos) {
      caja.append(el('article', { class: 'panel' }, el('h3', { text: c.title }), p(c.summary), p(`${c.hours} h orientativas`, 'mut'),
        mios.has(c.id) ? enlace('Entrar', `#curso/${c.id}`) : boton('Apuntarme', async () => { await client.rpc('enroll_open_course', { cid: c.id }); location.hash = `curso/${c.id}`; }, 'btn main sm')));
    }
    if (!abiertos.length) caja.append(p('Ahora mismo no hay cursos abiertos.'));
  },
  async curso(caja, r) {
    const m = (await matriculas()).find((x) => x.course_id === r.curso);
    if (!m) { caja.append(p('No estás inscrito en este curso.'), enlace('Ver cursos', '#catalogo')); return; }
    const d = await datosCurso(r.curso), g = progreso(d.acts, d.hechas);
    const a = d.acts.find((x) => x.id === r.actividad) || siguiente(d.acts, d.hechas);
    const [notas] = await client.rpc('course_grade', { eid: m.id });
    // Se fija la unidad abierta en la direccion: al completarla no se salta sola a la siguiente.
    if (a && r.actividad !== a.id) history.replaceState(null, '', `#curso/${r.curso}/${a.id}`);
    caja.append(el('h2', { text: m.courses?.title || 'Curso' }), barra(g), p(`${g.hechas} de ${g.total} unidades (${g.pct} %)`, 'mut'), p(resumenNota(notas)));
    if (!a) { caja.append(p('El contenido de este curso todavía se está preparando.', 'aviso')); return; }
    const mods = await client.select('modules', `course_id=eq.${r.curso}&select=id,title&order=position`);
    const indice = el('nav', { 'aria-label': 'Contenido del curso' });
    for (const mod of mods) indice.append(el('details', { open: true }, el('summary', { text: mod.title }), el('ol', {}, ...d.acts.filter((x) => x.module_id === mod.id).map((x) =>
      el('li', {}, el('a', { href: `#curso/${r.curso}/${x.id}`, 'aria-current': x.id === a.id ? 'page' : null, text: `${d.hechas.has(x.id) ? '✓ ' : ''}${x.title}` }), d.hechas.has(x.id) ? el('span', { class: 'vh', text: ' (completada)' }) : null)))));
    const cuerpo = el('article', { class: 'panel' }, el('h3', { text: a.title }));
    const [examen] = await client.select('exams', `course_id=eq.${r.curso}&select=id`);
    if (examen) indice.append(el('p', {}, enlace('Examen final', `#examen/${r.curso}`, 'btn sm')));
    caja.append(indice, cuerpo);
    const sig = d.acts[d.acts.indexOf(a) + 1];
    if (a.kind === 'quiz') await cuestionario(cuerpo, a, d);
    else {
      for (const b of a.content?.bloques || []) cuerpo.append(b.h ? el('h4', { text: b.h }) : b.ul ? el('ul', {}, ...b.ul.map((t) => el('li', { text: t }))) : p(b.p || ''));
      if (!a.content?.bloques?.length) cuerpo.append(p('El contenido de esta unidad todavía se está preparando.', 'aviso'));
      else if (d.hechas.has(a.id)) cuerpo.append(p('Unidad completada ✓', 'res ok'));
      else if (a.graded) cuerpo.append(p('Esta actividad la califica tu instructor.', 'mut'));
      else cuerpo.append(boton('Marcar como hecha', async () => { await client.insert('activity_progress', { user_id: yo.id, activity_id: a.id }); await pinta(); }, 'btn main sm'));
    }
    if (sig) cuerpo.append(el('p', {}, enlace('Siguiente unidad →', `#curso/${r.curso}/${sig.id}`)));
  },
  async calendario(caja) {
    const es = await client.select('my_calendar', 'select=course_id,course_title,title,at,kind&order=at');
    const tipos = { entrega: 'Entrega', cierre: 'Cierra', examen: 'Examen' };
    caja.append(el('h2', { text: 'Calendario' }));
    const proximos = es.filter((e) => Date.parse(e.at) >= Date.now());
    if (!proximos.length) caja.append(p('No tienes plazos próximos.'));
    for (const e of proximos) caja.append(el('article', { class: 'panel' }, el('h3', { text: e.title }),
      p(`${tipos[e.kind] || 'Plazo'} · ${e.course_title} · ${new Date(e.at).toLocaleString('es-ES', { dateStyle: 'long', timeStyle: 'short' })}`, 'mut'),
      enlace('Ir al curso', `#curso/${e.course_id}`)));
  },
  async avisos(caja) {
    const ns = await client.select('notifications', 'select=id,title,body,read_at,created_at&order=created_at.desc&limit=50');
    caja.append(el('h2', { text: 'Avisos' }));
    if (!ns.length) caja.append(p('No tienes avisos.'));
    for (const n of ns) caja.append(el('article', { class: 'panel' }, el('h3', { text: n.title }), p(n.body), p(fecha(n.created_at), 'mut'),
      n.read_at ? null : boton('Marcar como leído', async () => { await client.update('notifications', `id=eq.${n.id}`, { read_at: new Date().toISOString() }); await pinta(); })));
  },
  async certificados(caja) {
    const cs = await client.select('certificates', `user_id=eq.${yo.id}&select=verification_code,issued_at,revoked_at,courses(title)&order=issued_at.desc`);
    caja.append(el('h2', { text: 'Mis certificados' }));
    if (!cs.length) caja.append(p('Todavía no tienes certificados. Aparecerán aquí cuando se emitan.'));
    for (const c of cs) caja.append(el('article', { class: 'panel' }, el('h3', { text: c.courses?.title || 'Curso' }), p(`${c.revoked_at ? 'Revocado' : 'Emitido el ' + fecha(c.issued_at)} · ${c.verification_code}`, 'mut'),
      enlace('Verificar', `verificar.html?codigo=${encodeURIComponent(c.verification_code)}`, 'btn sm')));
    // La verificacion se abre en otra pestana para no perder la sesion, que solo vive en memoria.
    for (const a of caja.querySelectorAll('a[href^="verificar"]')) { a.target = '_blank'; a.rel = 'noopener'; }
  }
};

async function cuestionario(caja, a, d) {
  if (d.hechas.has(a.id)) caja.append(p(`Aprobado. Tu mejor nota: ${num(d.hechas.get(a.id) ?? 0)} sobre 100. Puedes repetirlo.`, 'res ok'));
  const preguntas = await client.rpc('quiz_get', { aid: a.id });
  if (!preguntas.length) { caja.append(p('El cuestionario todavía se está preparando.', 'aviso')); return; }
  const campos = preguntas.map((q, i) => el('fieldset', {}, el('legend', { text: `${i + 1}. ${q.prompt}` }),
    ...q.options.map((o) => el('label', { class: 'op' }, el('input', { type: 'radio', name: q.question_id, value: o.id, required: true }), el('span', { text: o.text }))), el('p', { class: 'fb', hidden: true })));
  const enviar = el('button', { type: 'submit', class: 'btn main sm', text: 'Comprobar' }), res = el('p', { class: 'res', role: 'status' });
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
      res.after(r.passed ? boton('Actualizar progreso', pinta) : boton('Repetir', pinta));
    });
  });
  caja.append(form);
}

async function pinta() {
  salirDelExamen();
  const r = ruta(location.hash), mio = ++turno, caja = el('div');
  vista.replaceChildren(p('Cargando…', 'mut'));
  try {
    await conSesion(() => VISTAS[r.vista](caja, r));
    if (mio === turno) vista.replaceChildren(caja);
  } catch (e) {
    if (mio === turno) { vista.replaceChildren(boton('Reintentar', pinta)); aviso(explica(e), true); }
  }
}

async function arranca() {
  if (!config.supabaseUrl || !config.anonKey) { $('#c-sin-servicio').hidden = false; return; }
  client = createClient({ url: config.supabaseUrl, anonKey: config.anonKey });
  const q = new URLSearchParams(location.search), code = q.get('code'), curso = q.get('curso');
  if (curso && /^[a-z0-9-]{3,80}$/.test(curso)) sessionStorage.setItem('curso_pedido', curso);
  const redirect = location.origin + location.pathname;
  const entra = (prov) => async () => location.assign(await client.urlOAuth(prov, redirect));
  $('#login-google').addEventListener('click', (e) => accion(e.currentTarget, entra('google')));
  const pid = $('#login-placetaid');
  if (config.placetaIdProvider) pid.addEventListener('click', () => accion(pid, entra(config.placetaIdProvider))); else { pid.disabled = true; pid.title = 'PlacetaID aún no está configurado'; }
  $('#cerrar-sesion').addEventListener('click', async () => { try { await client.cierra(); } finally { location.assign(redirect); } });
  if (!code) { $('#c-acceso').hidden = false; return; }
  history.replaceState(null, '', redirect + location.hash);
  try { await client.canjeaCodigo(code); yo = await client.usuario(); }
  catch { $('#c-acceso').hidden = false; aviso('No se pudo completar el acceso. Inténtalo de nuevo.', true); return; }
  const pedido = sessionStorage.getItem('curso_pedido'); sessionStorage.removeItem('curso_pedido');
  if (pedido) history.replaceState(null, '', `${redirect}?curso=${pedido}#catalogo`);
  $('#c-app').hidden = false;
  window.addEventListener('hashchange', () => { aviso(''); pinta().then(() => $('#c-titulo').focus()); });
  const roles = await client.select('user_roles', `user_id=eq.${yo.id}&select=role`).catch(() => []);
  $('#nav-instructor').hidden = !roles.some((x) => x.role === 'instructor');
  await pinta();
}
arranca();
