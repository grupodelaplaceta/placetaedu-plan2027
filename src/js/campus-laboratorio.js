// Entrega de laboratorios corregidos en el servidor (archivo .xlsx). Muestra la nota, la rubrica y el historial.
// El archivo se envia tal cual a /api/laboratorio; el navegador no corrige nada (seria facil de falsear).
const MAX = 2 * 1024 * 1024;
const ultimo = new Map();   // ultimo informe por actividad: sobrevive al repintado tras aprobar
const MENSAJES = {
  forbidden: 'No estás matriculado en este curso o tu sesión ha caducado. Vuelve a entrar.',
  sin_sesion: 'Tu sesión ha caducado. Vuelve a entrar.',
  not_configured: 'La corrección automática no está disponible en este momento.',
  fallo_interno: 'No se ha podido corregir. Inténtalo de nuevo en unos minutos.',
  curso_cerrado: 'Ya tienes el certificado de este curso: queda en solo lectura.',
};
// Con el certificado emitido: sin entregas; quedan el ultimo informe y el historial.
function cerrado(caja, a, { el, p, client, yo }) {
  const panel = el('section', { class: 'panel entrega-lab', 'aria-labelledby': `lab-${a.id}` }, el('h4', { id: `lab-${a.id}`, text: 'Laboratorio cerrado' }),
    p('Ya tienes el certificado de este curso, así que no se admiten más entregas. Puedes repasar el enunciado y tus resultados.', 'mut'));
  if (ultimo.has(a.id)) panel.append(informe(ultimo.get(a.id), el, p));
  caja.append(panel);
  historial(panel, a, { el, p, client, yo });
}

export function vistaLaboratorio(caja, a, ay) {
  if (ay.soloLectura) return cerrado(caja, a, ay);
  if (a.content?.interactivo) return vistaInteractivo(caja, a, ay);
  const { el, p, client, yo, alTerminar } = ay;
  const panel = el('section', { class: 'panel entrega-lab', 'aria-labelledby': `lab-${a.id}` }, el('h4', { id: `lab-${a.id}`, text: 'Entrega y corrección automática' }));
  const archivo = el('input', { type: 'file', id: `xlsx-${a.id}`, accept: '.xlsx,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', required: true });
  const estado = el('p', { class: 'mut', role: 'status', 'aria-live': 'polite' });
  const resultado = el('div');
  if (ultimo.has(a.id)) resultado.append(informe(ultimo.get(a.id), el, p));
  const enviar = el('button', { class: 'btn main sm', type: 'submit', text: 'Subir y corregir' });
  const form = el('form', { class: 'subida' }, el('label', { for: `xlsx-${a.id}`, text: 'Tu archivo .xlsx (máximo 2 MB)' }), archivo, enviar);
  form.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const f = archivo.files?.[0];
    if (!f) { estado.textContent = 'Elige un archivo .xlsx.'; return; }
    if (f.size > MAX) { estado.textContent = 'El archivo supera los 2 MB.'; return; }
    if (!/\.xlsx$/i.test(f.name)) { estado.textContent = 'El archivo debe tener la extensión .xlsx.'; return; }
    enviar.disabled = true; estado.textContent = 'Corrigiendo tu presupuesto…'; resultado.replaceChildren();
    try {
      const r = await fetch(`/api/laboratorio?actividad=${encodeURIComponent(a.id)}`, { method: 'POST', credentials: 'same-origin', headers: { 'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' }, body: f });
      const d = await r.json().catch(() => ({}));
      if (!r.ok) { estado.textContent = d.mensaje || MENSAJES[d.error] || 'No se ha podido corregir el archivo.'; return; }
      estado.textContent = '';
      ultimo.set(a.id, d);
      resultado.append(informe(d, el, p));
      if (d.guardado?.passed) await alTerminar();   // repinta: el informe se vuelve a mostrar desde «ultimo»
    } catch { estado.textContent = 'No hay conexión. Inténtalo de nuevo.'; } finally { enviar.disabled = false; }
  });
  panel.append(form, estado, resultado);
  caja.append(panel);
  historial(panel, a, { el, p, client, yo });
}

function informe(d, el, p) {
  const g = d.guardado || {};
  const titulo = g.copia ? 'Entrega no válida: el mismo archivo ya lo ha entregado otra persona. Se revisará.'
    : `${String(d.nota).replace('.', ',')} / 100 · ${d.superado ? (d.nivel === 'superado' ? 'superado' : `superado · nivel ${d.nivel}`) : 'no superado (mínimo 50)'}`;
  const tabla = el('table', { class: 't rubrica' }, el('caption', { text: 'Corrección por criterios' }),
    el('tr', {}, ...['Criterio', 'Puntos', 'Comentario'].map((t) => el('th', { scope: 'col', text: t }))),
    ...d.criterios.map((c) => el('tr', { class: c.puntos >= c.max ? 'ok' : c.puntos > 0 ? 'medio' : 'mal' },
      el('td', { text: c.criterio }), el('td', { text: `${String(c.puntos).replace('.', ',')} / ${c.max}` }), el('td', { text: c.detalle }))));
  return el('div', { class: 'informe-lab' }, p(titulo, g.copia || !d.superado ? 'res mal' : 'res ok'), el('div', { class: 'tabla-wrap' }, tabla),
    p('Cuenta tu mejor nota. Puedes mejorar tu entrega y volver a enviarla (hasta 20 veces al día).', 'mut'));
}

async function historial(panel, a, { el, p, client, yo }) {
  const xs = await client.select('lab_attempts', `activity_id=eq.${a.id}&user_id=eq.${yo.id}&select=score,passed,copia,at&order=at.desc&limit=5`).catch(() => []);
  if (!xs.length) return;
  panel.append(el('details', { class: 'hist-lab' }, el('summary', { text: `Tus últimas entregas (${xs.length})` }),
    el('ul', {}, ...xs.map((x) => el('li', { text: `${new Date(x.at).toLocaleString('es-ES', { dateStyle: 'short', timeStyle: 'short' })} · ${String(x.score).replace('.', ',')} / 100${x.copia ? ' · copia' : x.passed ? ' · superado' : ''}` })))));
}

// Laboratorios interactivos (LAB-CIB-*): el formulario sale del enunciado de la unidad; las claves solo estan en el servidor.
function vistaInteractivo(caja, a, { el, p, client, yo, alTerminar }) {
  const L = a.content.interactivo, n = (x) => `${a.id}-${x}`;
  const panel = el('section', { class: 'panel entrega-lab lab-int', 'aria-labelledby': n('t') }, el('h4', { id: n('t'), text: 'Laboratorio interactivo' }), p(L.contexto, 'mut'));
  const form = el('form', { class: 'lab-form' });
  const radio = (grupo, valor, texto) => el('label', { class: 'op' }, el('input', { type: 'radio', name: grupo, value: valor }), el('span', { text: texto }));
  const casilla = (grupo, valor, texto) => el('label', { class: 'op' }, el('input', { type: 'checkbox', name: grupo, value: valor }), el('span', { text: texto }));
  let recoge;
  if (L.tipo === 'clasificar') {
    for (const m of L.mensajes) {
      const senales = el('fieldset', { class: 'senales' }, el('legend', { text: 'Señales (si es fraude)' }), ...L.indicadores.map((i) => casilla(n(`${m.id}-s`), i.id, i.texto)));
      form.append(el('article', { class: 'msg' }, el('p', { class: 'msg-cab' }, el('span', { class: 'chip', text: m.canal }), el('b', { text: m.de })),
        m.asunto ? el('p', { class: 'msg-asunto', text: m.asunto }) : null, el('p', { class: 'msg-texto', text: m.texto }),
        el('fieldset', {}, el('legend', { text: '¿Cómo lo clasificas?' }), radio(n(`${m.id}-c`), 'legitimo', 'Legítimo'), radio(n(`${m.id}-c`), 'fraude', 'Fraude')), senales));
    }
    recoge = () => Object.fromEntries(L.mensajes.map((m) => {
      const c = form.querySelector(`input[name="${n(`${m.id}-c`)}"]:checked`)?.value;
      return [m.id, { fraude: c ? c === 'fraude' : null, senales: [...form.querySelectorAll(`input[name="${n(`${m.id}-s`)}"]:checked`)].map((x) => x.value) }];
    }));
  } else if (L.tipo === 'configurar') {
    for (const x of L.ajustes) form.append(el('fieldset', { class: 'ajuste' }, el('legend', { text: x.titulo }), ...x.opciones.map(([v, t]) => radio(n(x.id), v, t))));
    const tabla = el('div', { class: 'permisos' }, ...L.permisos.apps.map((ap) => el('fieldset', { class: 'ajuste' }, el('legend', { text: `${ap.app} pide: ${ap.permiso}` }), ...L.permisos.opciones.map(([v, t]) => radio(n(ap.id), v, t)))));
    form.append(el('h5', { text: L.permisos.titulo }), tabla);
    const valor = (g) => form.querySelector(`input[name="${n(g)}"]:checked`)?.value ?? null;
    recoge = () => ({ ajustes: Object.fromEntries(L.ajustes.map((x) => [x.id, valor(x.id)])), permisos: Object.fromEntries(L.permisos.apps.map((ap) => [ap.id, valor(ap.id)])) });
  } else if (L.tipo === 'incidentes') {
    const ordenes = {};
    for (const c of L.casos) {
      const orden = [...c.pasos];
      ordenes[c.id] = orden;
      const lista = el('ol', { class: 'ordenar' });
      const pinta = () => lista.replaceChildren(...orden.map((s, i) => el('li', {}, el('span', { text: s.texto }),
        el('span', { class: 'mueve' }, boton(el, '↑', `Subir: ${s.texto}`, i === 0, () => { [orden[i - 1], orden[i]] = [orden[i], orden[i - 1]]; pinta(); lista.querySelectorAll('button')[Math.max(0, (i - 1) * 2)]?.focus(); }),
          boton(el, '↓', `Bajar: ${s.texto}`, i === orden.length - 1, () => { [orden[i + 1], orden[i]] = [orden[i], orden[i + 1]]; pinta(); lista.querySelectorAll('button')[Math.min(orden.length * 2 - 1, (i + 1) * 2 + 1)]?.focus(); })))));
      pinta();
      form.append(el('article', { class: 'caso' }, el('h5', { text: c.titulo }), p(c.situacion),
        el('fieldset', {}, el('legend', { text: '¿Qué haces primero?' }), ...c.primera.map(([v, t]) => radio(n(`${c.id}-p`), v, t))),
        el('fieldset', {}, el('legend', { text: 'Ordena los pasos (del primero al último)' }), lista),
        el('fieldset', {}, el('legend', { text: '¿A quién hay que avisar?' }), ...c.avisar.map(([v, t]) => casilla(n(`${c.id}-a`), v, t)))));
    }
    recoge = () => Object.fromEntries(L.casos.map((c) => [c.id, { primera: form.querySelector(`input[name="${n(`${c.id}-p`)}"]:checked`)?.value ?? null,
      orden: ordenes[c.id].map((s) => s.id), avisar: [...form.querySelectorAll(`input[name="${n(`${c.id}-a`)}"]:checked`)].map((x) => x.value) }]));
  } else { panel.append(p('Este laboratorio no se puede mostrar en esta versión del campus.', 'aviso')); caja.append(panel); return; }
  const estado = el('p', { class: 'mut', role: 'status', 'aria-live': 'polite' }), resultado = el('div');
  if (ultimo.has(a.id)) resultado.append(informe(ultimo.get(a.id), el, p));
  const enviar = el('button', { class: 'btn main sm', type: 'submit', text: 'Enviar y corregir' });
  form.append(enviar);
  form.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    enviar.disabled = true; estado.textContent = 'Corrigiendo…'; resultado.replaceChildren();
    try {
      const r = await fetch(`/api/laboratorio?actividad=${encodeURIComponent(a.id)}`, { method: 'POST', credentials: 'same-origin', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ respuestas: recoge() }) });
      const d = await r.json().catch(() => ({}));
      if (!r.ok) { estado.textContent = d.mensaje || MENSAJES[d.error] || 'No se ha podido corregir.'; return; }
      estado.textContent = ''; ultimo.set(a.id, d); resultado.append(informe(d, el, p));
      resultado.scrollIntoView({ block: 'start' });
      if (d.guardado?.passed) await alTerminar();
    } catch { estado.textContent = 'No hay conexión. Inténtalo de nuevo.'; } finally { enviar.disabled = false; }
  });
  panel.append(form, estado, resultado);
  caja.append(panel);
  historial(panel, a, { el, p, client, yo });
}
function boton(el, texto, etiqueta, desactivado, fn) {
  const b = el('button', { type: 'button', class: 'btn sm', text: texto, 'aria-label': etiqueta, disabled: desactivado || null });
  b.addEventListener('click', fn); return b;
}
