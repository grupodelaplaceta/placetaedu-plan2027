// Panel de instructor. Los permisos los comprueba el servidor en cada operacion.
import { num } from './campus-core.js';

export async function vistaInstructor(caja, { client, yo, el, p, boton, aviso, repinta }) {
  const [alumnado, cursos] = await Promise.all([client.rpc('instructor_roster'), client.select('courses', `owner_id=eq.${yo.id}&select=id,title&order=title`)]);
  caja.append(el('h2', { text: 'Mi alumnado' }));
  if (!alumnado.length) caja.append(p('Todavía no hay estudiantes en tus grupos o cursos.'));
  else caja.append(el('div', { class: 'tabla-wrap' }, el('table', { class: 't' },
    el('tr', {}, ...['Estudiante', 'Curso', 'Centro', 'Unidades', 'Media', 'Estado'].map((t) => el('th', { scope: 'col', text: t }))),
    ...alumnado.map((a) => el('tr', {}, ...[a.student, a.course_title, a.center_name || '—', `${a.units_done} de ${a.units_total}`, num(a.average ?? 0), a.passed ? 'Aprobado' : 'En curso'].map((t) => el('td', { text: t })))))));

  const calificables = alumnado.filter((a) => a.can_grade);
  if (cursos.length) {
    const ids = cursos.map((c) => c.id).join(',');
    const [actividades, examenes] = await Promise.all([
      client.select('activities', `course_id=in.(${ids})&graded=is.true&kind=neq.quiz&select=id,course_id,title&order=position`),
      client.select('exams', `course_id=in.(${ids})&select=id,course_id`)
    ]);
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
      const intentos = await client.select('exam_attempts', `exam_id=in.(${examenes.map((x) => x.id).join(',')})&review=eq.pending&status=neq.in_progress&select=id,score,started_at,exam_events(kind),exams(courses(title))&order=started_at`);
      caja.append(el('h2', { text: 'Exámenes por revisar' }));
      if (!intentos.length) caja.append(p('No hay intentos pendientes.', 'mut'));
      for (const i of intentos) {
        const revisa = (review) => async () => { await client.update('exam_attempts', `id=eq.${i.id}`, { review }); await repinta(); };
        caja.append(el('article', { class: 'panel' }, el('h3', { text: i.exams?.courses?.title || 'Examen' }),
          p(`${new Date(i.started_at).toLocaleString('es-ES')} · nota ${num(i.score ?? 0)} · incidencias: ${i.exam_events?.length || 0}`),
          boton('Dar por válido', revisa('valid')), boton('Invalidar', async () => { if (window.confirm('¿Invalidar este intento? Dejará de contar para la nota.')) await revisa('invalid')(); })));
      }
    }
  }

  caja.append(el('h2', { text: 'Crear un grupo' }));
  if (!cursos.length) { caja.append(p('Para crear grupos necesitas ser responsable de algún curso. Pídelo al equipo de PlacetaEDU.', 'mut')); return; }
  const curso = el('select', { id: 'g-curso' }, ...cursos.map((c) => el('option', { value: c.id, text: c.title })));
  const centro = el('input', { id: 'g-centro', maxlength: 160 }), plazas = el('input', { id: 'g-plazas', type: 'number', min: 1, max: 1000 }), salida = el('p', { class: 'res ok', role: 'status' });
  caja.append(el('label', { for: 'g-curso', text: 'Curso' }), curso, el('label', { for: 'g-centro', text: 'Centro' }), centro, el('label', { for: 'g-plazas', text: 'Plazas (opcional)' }), plazas,
    el('p', {}, boton('Generar código', async () => {
      const c = await client.rpc('create_group', { cid: curso.value, centro: centro.value, plazas: plazas.value ? Number(plazas.value) : null });
      salida.textContent = `Código del grupo: ${c}. Cópialo ahora: no se puede volver a consultar.`;
    }, 'btn main sm')), salida);
}
