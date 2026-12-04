// Entrega de laboratorios corregidos en el servidor (archivo .xlsx). Muestra la nota, la rubrica y el historial.
// El archivo se envia tal cual a /api/laboratorio; el navegador no corrige nada (seria facil de falsear).
const MAX = 2 * 1024 * 1024;
const ultimo = new Map();   // ultimo informe por actividad: sobrevive al repintado tras aprobar
const MENSAJES = {
  forbidden: 'No estás matriculado en este curso o tu sesión ha caducado. Vuelve a entrar.',
  sin_sesion: 'Tu sesión ha caducado. Vuelve a entrar.',
  not_configured: 'La corrección automática no está disponible en este momento.',
  fallo_interno: 'No se ha podido corregir. Inténtalo de nuevo en unos minutos.',
};

export function vistaLaboratorio(caja, a, { el, p, client, yo, alTerminar }) {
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
    p('Cuenta tu mejor nota. Puedes corregir el archivo y volver a subirlo (hasta 20 veces al día).', 'mut'));
}

async function historial(panel, a, { el, p, client, yo }) {
  const xs = await client.select('lab_xlsx_attempts', `activity_id=eq.${a.id}&user_id=eq.${yo.id}&select=score,passed,copia,at&order=at.desc&limit=5`).catch(() => []);
  if (!xs.length) return;
  panel.append(el('details', { class: 'hist-lab' }, el('summary', { text: `Tus últimas entregas (${xs.length})` }),
    el('ul', {}, ...xs.map((x) => el('li', { text: `${new Date(x.at).toLocaleString('es-ES', { dateStyle: 'short', timeStyle: 'short' })} · ${String(x.score).replace('.', ',')} / 100${x.copia ? ' · copia' : x.passed ? ' · superado' : ''}` })))));
}
