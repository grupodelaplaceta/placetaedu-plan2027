// Panel de instructor. Los permisos los comprueba el servidor en cada operacion.
import { num, leePreguntas } from './campus-core.js';

export async function vistaInstructor(caja, { client, yo, el, p, boton, aviso, repinta }) {
  const [alumnado, cursos, imparte] = await Promise.all([client.rpc('instructor_roster'), client.select('courses', `owner_id=eq.${yo.id}&select=id,title&order=title`), client.rpc('my_teaching')]);
  caja.append(el('h2', { text: 'Mi alumnado' }));
  if (!alumnado.length) caja.append(p('Todavía no hay estudiantes en tus grupos o cursos.'));
  else caja.append(el('div', { class: 'tabla-wrap' }, el('table', { class: 't' },
    el('tr', {}, ...['Estudiante', 'Curso', 'Centro', 'Unidades', 'Media', 'Estado'].map((t) => el('th', { scope: 'col', text: t }))),
    ...alumnado.map((a) => el('tr', {}, ...[a.student, a.course_title, a.center_name || '—', `${a.units_done} de ${a.units_total}`, num(a.average ?? 0), a.passed ? 'Aprobado' : 'En curso'].map((t) => el('td', { text: t })))))));

  const calificables = alumnado.filter((a) => a.can_grade);
  if (cursos.length || calificables.length) {
    const ids = [...new Set([...cursos.map((c) => c.id), ...calificables.map((a) => a.course_id)])].join(',');
    const [actividades, examenes] = await Promise.all([
      client.select('activities', `course_id=in.(${ids})&graded=is.true&kind=neq.quiz&select=id,course_id,title&order=position`),
      client.select('exams', `course_id=in.(${ids})&select=id,course_id`)
    ]);
    const matriculas = await client.select('enrollments', `course_id=in.(${ids})&select=id,user_id`);
    const nombre = (uid) => { const m = matriculas.find((x) => x.user_id === uid); return calificables.find((a) => a.enrollment_id === m?.id)?.student || 'Estudiante'; };
    caja.append(el('h2', { text: 'Calificar actividades' }));
    const opciones = calificables.flatMap((a) => actividades.filter((x) => x.course_id === a.course_id).map((x) => ({ eid: a.enrollment_id, aid: x.id, texto: `${a.student} · ${x.title}` })));
    if (!opciones.length) caja.append(p('No hay actividades pendientes de calificación manual.', 'mut'));
    else {
      const sel = el('select', { id: 'cal-que' }, ...opciones.map((o, i) => el('option', { value: i, text: o.texto })));
      const nota = el('input', { id: 'cal-nota', type: 'number', min: 0, max: 100, step: '0.5' });
      caja.append(el('label', { for: 'cal-que', text: 'Estudiante y actividad' }), sel, el('label', { for: 'cal-nota', text: 'Nota (0 a 100)' }), nota,
        el('p', {}, boton('Guardar nota', async () => {
          if (nota.value === '' || !nota.checkValidity()) { aviso('Escribe una nota entre 0 y 100.', true); return; }
          const o = opciones[sel.value];
          await client.rpc('set_activity_score', { eid: o.eid, aid: o.aid, nota: Number(nota.value) });
          await repinta(); aviso('Nota guardada.');
        }, 'btn main sm')));
    }
    if (examenes.length) {
      const intentos = await client.select('exam_attempts', `exam_id=in.(${examenes.map((x) => x.id).join(',')})&review=eq.pending&status=neq.in_progress&select=id,user_id,score,started_at,exam_events(kind),exams(courses(title))&order=started_at`);
      caja.append(el('h2', { text: 'Exámenes por revisar' }));
      if (!intentos.length) caja.append(p('No hay intentos pendientes.', 'mut'));
      for (const i of intentos) {
        const revisa = (review) => async () => { await client.update('exam_attempts', `id=eq.${i.id}`, { review }); await repinta(); };
        caja.append(el('article', { class: 'panel' }, el('h3', { text: `${nombre(i.user_id)} · ${i.exams?.courses?.title || 'Examen'}` }),
          p(`${new Date(i.started_at).toLocaleString('es-ES')} · nota ${num(i.score ?? 0)} · incidencias: ${i.exam_events?.length || 0}`),
          boton('Dar por válido', revisa('valid')), boton('Invalidar', async () => { if (window.confirm('¿Invalidar este intento? Dejará de contar para la nota.')) await revisa('invalid')(); })));
      }
    }
  }

  if (cursos.length) editorExamen(caja, cursos, { client, el, p, boton, aviso });

  caja.append(el('h2', { text: 'Crear un grupo' }));
  if (!imparte.length) { caja.append(p('Todavía no tienes cursos asignados, ni propios ni de un centro adscrito. Pídelo al equipo de PlacetaEDU.', 'mut')); return; }
  const curso = el('select', { id: 'g-curso' }, ...imparte.map((o, i) => el('option', { value: i, text: `${o.course_title} · ${o.center_name || 'Plataforma'}` })));
  const centro = el('input', { id: 'g-centro', maxlength: 160 }), plazas = el('input', { id: 'g-plazas', type: 'number', min: 1, max: 1000 }), salida = el('p', { class: 'res ok', role: 'status' });
  const libre = el('div', {}, el('label', { for: 'g-centro', text: 'Nombre del grupo o entidad' }), centro);
  const ajusta = () => { libre.hidden = !!imparte[curso.value || 0].center_id; };
  curso.addEventListener('change', ajusta); ajusta();
  caja.append(el('label', { for: 'g-curso', text: 'Curso y centro' }), curso, libre, el('label', { for: 'g-plazas', text: 'Plazas (opcional)' }), plazas,
    el('p', {}, boton('Generar código', async () => {
      const o = imparte[curso.value || 0];
      const c = await client.rpc('create_group', { cid: o.course_id, centro: o.center_name || centro.value, plazas: plazas.value ? Number(plazas.value) : null, centro_id: o.center_id });
      salida.textContent = `Código del grupo: ${c}. Cópialo ahora: no se puede volver a consultar.`;
    }, 'btn main sm')), salida);
}

function editorExamen(caja, cursos, { client, el, p, boton, aviso }) {
  const campo = (id, texto, control) => [el('label', { for: id, text: texto }), control];
  const numero = (id, valor, min, max) => el('input', { id, type: 'number', min, max, value: valor, required: true });
  const curso = el('select', { id: 'x-curso' }, ...cursos.map((c) => el('option', { value: c.id, text: c.title })));
  const minutos = numero('x-min', 30, 1, 360), cuantas = numero('x-num', 10, 1, 200), intentos = numero('x-int', 1, 1, 10), peso = numero('x-peso', 60, 1, 100);
  const texto = el('textarea', { id: 'x-preg', rows: 12, spellcheck: 'true', placeholder: '¿Enunciado de la pregunta?\n- Opción incorrecta\n* Opción correcta\n\n¿Siguiente pregunta?\n* Opción correcta\n- Opción incorrecta' });
  const salida = el('p', { class: 'res', role: 'status' });
  const dice = (t, ok) => { salida.textContent = t; salida.className = 'res ' + (ok ? 'ok' : 'falta'); };
  caja.append(el('h2', { text: 'Examen final' }),
    p('Crea el examen de un curso. Si ya existe y nadie lo ha empezado, se sustituye entero. Escribe un banco con más preguntas de las que tendrá cada intento.', 'mut'),
    ...campo('x-curso', 'Curso', curso), ...campo('x-min', 'Duración en minutos', minutos), ...campo('x-num', 'Preguntas por intento', cuantas),
    ...campo('x-int', 'Intentos permitidos', intentos), ...campo('x-peso', 'Peso en la nota', peso),
    ...campo('x-preg', 'Preguntas: una línea en blanco entre ellas; «*» marca la correcta y «-» las demás', texto),
    el('p', {}, boton('Guardar examen', async () => {
      aviso('');
      const r = leePreguntas(texto.value);
      if (r.error) { dice(r.error, false); return; }
      if (![minutos, cuantas, intentos, peso].every((c) => c.checkValidity())) { dice('Revisa los números del examen.', false); return; }
      if (Number(cuantas.value) > r.preguntas.length) { dice(`Has escrito ${r.preguntas.length} preguntas y cada intento pide ${cuantas.value}.`, false); return; }
      await client.rpc('save_exam', { cid: curso.value, minutos: Number(minutos.value), por_intento: Number(cuantas.value), intentos: Number(intentos.value), peso: Number(peso.value), preguntas: r.preguntas });
      dice(`Examen guardado con ${r.preguntas.length} preguntas.`, true);
    }, 'btn main sm')), salida);
}
