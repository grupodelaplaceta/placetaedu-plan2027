// Examen final. El servidor elige las preguntas, fija el plazo y corrige; aqui solo se muestran y se registran incidencias.
import { reloj, estadoExamen, num } from './campus-core.js';

let limpiar = null;
export function salirDelExamen() { if (limpiar) limpiar(); }

export async function vistaExamen(caja, cursoId, { client, yo, el, p, enlace, boton, accion }) {
  caja.append(el('h2', { text: 'Examen final' }), enlace('← Volver al curso', `#curso/${cursoId}`));
  const [x] = await client.select('exams', `course_id=eq.${cursoId}&select=id,title,duration_minutes,question_count,max_attempts`);
  if (!x) { caja.append(p('Este curso todavía no tiene examen.', 'aviso')); return; }
  const intentos = await client.select('exam_attempts', `exam_id=eq.${x.id}&user_id=eq.${yo.id}&select=id,status,score,review,deadline_at,started_at&order=started_at.desc`);
  const e = estadoExamen(x, intentos);
  const [cert] = await client.select('certificates', `course_id=eq.${cursoId}&user_id=eq.${yo.id}&revoked_at=is.null&select=verification_code`).catch(() => []);
  const zona = el('div', { class: 'panel' });
  caja.append(zona);
  zona.append(el('h3', { text: x.title }), p(`${x.question_count} preguntas · ${x.duration_minutes} minutos · intentos disponibles: ${e.quedan} de ${x.max_attempts}`));
  for (const i of intentos.filter((n) => n.score != null)) zona.append(p(`Intento del ${new Date(i.started_at).toLocaleDateString('es-ES')}: ${i.review === 'invalid' ? 'invalidado' : `${num(i.score)} sobre 100`}`, 'mut'));
  if (cert) { zona.append(p(`Ya tienes el certificado de este curso (código ${cert.verification_code}): el examen queda cerrado.`, 'res ok'), enlace('Ver mis certificados', '#certificados', 'btn sm')); return; }
  const sinEntregar = !e.abierto && intentos.find((n) => n.status === 'in_progress');
  if (sinEntregar) zona.append(p('Tienes un intento con el plazo agotado.', 'mut'), boton('Cerrar y puntuar', async () => { await client.rpc('exam_finish', { aid: sinEntregar.id }); location.reload(); }));
  if (!e.abierto && !e.quedan) { zona.append(p('No te quedan intentos.', 'res falta')); return; }
  if (!(await client.rpc('exam_unlocked', { eid: x.id }))) { zona.append(p('Completa todas las unidades obligatorias para abrir el examen.', 'aviso')); return; }
  const acepto = el('input', { type: 'checkbox', id: 'honestidad' });
  const msg = el('p', { class: 'res', role: 'status' });
  zona.append(p('Se registran los cambios de pestaña o ventana y los intentos de copiar o pegar. El tiempo sigue corriendo aunque cierres la página.', 'mut'),
    el('label', { class: 'op' }, acepto, el('span', { text: 'Haré el examen por mi cuenta y sin ayuda no permitida.' })), msg,
    boton(e.abierto ? 'Continuar el examen' : 'Empezar el examen', async () => {
      if (!acepto.checked) { msg.textContent = 'Marca la declaración para empezar.'; return; }
      await hacer(zona, await client.rpc('start_exam_attempt', { eid: x.id }));
    }, 'btn main sm'));

  async function hacer(zonaExamen, aid) {
    let n = 1, fin = false;
    const tiempo = el('p', { class: 'res', role: 'timer' }), hueco = el('div'), estado = el('p', { class: 'res falta', role: 'status' });
    const [primera] = await client.rpc('exam_question', { aid, n });
    if (!primera) throw new Error('Intento no disponible');
    zonaExamen.replaceChildren(tiempo, hueco, estado);
    const limite = Date.parse(primera.deadline_at);
    const registra = (k) => { if (!fin) client.rpc('exam_log_event', { aid, k }).catch(() => {}); };
    const oyentes = [[document, 'visibilitychange', () => { if (document.hidden) registra('tab_hidden'); }], [window, 'blur', () => registra('window_blur')], [window, 'offline', () => registra('offline')],
      ...['copy', 'paste', 'cut'].map((k) => [document, k, (ev) => { ev.preventDefault(); registra(k); }]),
      [document, 'contextmenu', (ev) => { ev.preventDefault(); registra('context_menu'); }], [window, 'beforeunload', (ev) => { ev.preventDefault(); ev.returnValue = ''; }]];
    for (const [o, t, f] of oyentes) o.addEventListener(t, f);
    const reloj1 = setInterval(() => { tiempo.textContent = `Tiempo restante: ${reloj(limite - Date.now())}`; if (Date.now() >= limite) entrega(); }, 500);
    limpiar = () => { fin = true; clearInterval(reloj1); for (const [o, t, f] of oyentes) o.removeEventListener(t, f); limpiar = null; };
    async function entrega() {
      if (fin) return;
      fin = true; clearInterval(reloj1);
      try {
        const nota = await client.rpc('exam_finish', { aid });
        client.api('postbecas', { accion: 'sincronizar' }).catch(() => {});
        limpiar?.();
        // El certificado se emite solo al superar el curso: se comprueba para decirlo en el momento.
        const [nuevo] = await client.select('certificates', `course_id=eq.${cursoId}&user_id=eq.${yo.id}&revoked_at=is.null&select=verification_code`).catch(() => []);
        zonaExamen.replaceChildren(...[el('h3', { text: 'Examen entregado' }), p(`Tu nota: ${num(nota)} sobre 100.`, 'res ok'),
          nuevo ? p(`¡Has superado el curso! Tu certificado ya está emitido (código ${nuevo.verification_code}) y te llega por correo.`, 'res ok') : p('El instructor o el equipo puede revisar las incidencias registradas.', 'mut'),
          nuevo ? enlace('Ver mis certificados', '#certificados', 'btn main sm') : null, enlace('Volver al curso', `#curso/${cursoId}`)].filter(Boolean));
      } catch {
        fin = false; estado.textContent = 'No se pudo entregar. Comprueba la conexión e inténtalo de nuevo.';
        hueco.replaceChildren(boton('Entregar examen', entrega, 'btn main sm'));
      }
    }
    function pinta(q) {
      const campo = el('fieldset', {}, el('legend', { text: `Pregunta ${n} de ${q.total}. ${q.prompt}` }),
        ...q.options.map((o) => el('label', { class: 'op' }, el('input', { type: 'radio', name: 'resp', value: o.id }), el('span', { text: o.text }))));
      hueco.replaceChildren(campo, boton(n === q.total ? 'Entregar examen' : 'Siguiente', async () => {
        const elegida = campo.querySelector('input:checked');
        if (!elegida) { estado.textContent = 'Elige una respuesta para continuar.'; return; }
        estado.textContent = '';
        await client.rpc('exam_answer', { aid, qid: q.question_id, oid: elegida.value });
        if (n === q.total) { await entrega(); return; }
        const [s] = await client.rpc('exam_question', { aid, n: n + 1 });
        if (!s) { await entrega(); return; }
        n += 1; pinta(s);
      }, 'btn main sm'));
    }
    pinta(primera);
  }
}
