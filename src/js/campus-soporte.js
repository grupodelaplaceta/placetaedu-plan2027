// Chat de soporte del curso (alumnado <-> administracion) y solicitud de alta en Cisco.
// Escribir y responder va siempre por funciones del servidor (support_send, admin_support_reply, cisco_solicita).
const hora = (s) => new Date(s).toLocaleString('es-ES', { dateStyle: 'short', timeStyle: 'short' });

// staff: true si mira administracion (sus mensajes a la derecha y el alumnado a la izquierda).
export function burbujas(el, msgs, staff = false) {
  return el('ol', { class: 'chat', 'aria-label': 'Mensajes' }, ...msgs.map((m) => {
    const mio = m.from_staff === staff, quien = m.from_staff ? (staff ? 'Soporte (equipo)' : 'Soporte') : (staff ? 'Estudiante' : 'Tú');
    return el('li', { class: mio ? 'chat-m yo' : 'chat-m staff' }, el('span', { class: 'chat-q', text: `${quien} · ${hora(m.created_at)}` }), el('p', { text: m.body }));
  }));
}

export async function panelSoporte(caja, cursoId, { el, p, client, yo, explica }) {
  const [hilo] = await client.select('support_threads', `course_id=eq.${cursoId}&user_id=eq.${yo.id}&select=id,status,pending_since`).catch(() => [null]);
  if (hilo === null) return;   // sin la actualizacion 0029
  const msgs = hilo ? await client.select('support_messages', `thread_id=eq.${hilo.id}&select=body,from_staff,created_at&order=created_at`).catch(() => []) : [];
  const texto = el('textarea', { id: `sop-${cursoId}`, rows: '3', maxlength: '2000', required: true });
  const enviar = el('button', { type: 'submit', class: 'btn main sm', text: 'Enviar a soporte' });
  const estado = el('p', { class: 'mut', role: 'status', 'aria-live': 'polite' });
  const form = el('form', { class: 'chat-form' }, el('label', { for: texto.id, text: 'Tu mensaje' }), texto, enviar, estado);
  const lista = el('div', {}, msgs.length ? burbujas(el, msgs) : p('Escribe tu duda sobre el curso. Te responderá el equipo de PlacetaEDU aquí y por correo.', 'mut'));
  form.addEventListener('submit', async (ev) => {
    ev.preventDefault();
    const t = texto.value.trim(); if (!t) return;
    enviar.disabled = true; estado.textContent = 'Enviando…';
    try {
      await client.rpc('support_send', { cid: cursoId, texto: t });
      texto.value = ''; estado.textContent = 'Enviado. Te responderemos lo antes posible.';
      const nuevos = await client.select('support_threads', `course_id=eq.${cursoId}&user_id=eq.${yo.id}&select=id`);
      lista.replaceChildren(burbujas(el, await client.select('support_messages', `thread_id=eq.${nuevos[0].id}&select=body,from_staff,created_at&order=created_at`)));
      client.api('cron/email', {}).catch(() => {});
    } catch (e) { estado.textContent = explica(e); } finally { enviar.disabled = false; }
  });
  const pendiente = hilo?.pending_since ? p(`Esperando respuesta desde ${hora(hilo.pending_since)}.`, 'mut') : null;
  caja.append(el('details', { class: 'panel soporte', open: Boolean(hilo?.pending_since) || null }, el('summary', {}, el('b', { text: 'Soporte al estudiante' }), msgs.length ? el('span', { class: 'cuenta', text: ` · ${msgs.length} mensaje(s)` }) : null),
    lista, pendiente, form));
}

const ESTADO = { sin_solicitar: 'Sin solicitar', pending: 'Solicitud en trámite', requested: 'Solicitud en trámite', active: 'Alta hecha', error: 'Necesita una corrección' };
export async function panelCisco(caja, eid, { el, p, client, aviso, explica, vinculado, repinta }) {
  const c = await client.rpc('my_cisco', { eid }).catch(() => null);
  if (!c) return;
  const cuerpo = [p(`Puedes hacer, además, el curso «Conciencia digital» de Cisco Networking Academy (gratuito, unas 6 horas).${vinculado ? ' Si lo superas, suma 200 Pz a tu PostBeca.' : ''}`, 'mut'),
    el('p', {}, el('b', { text: 'Estado: ' }), el('span', { text: c.pasado ? 'Superado y confirmado ✓' : ESTADO[c.estado] || c.estado }))];
  if (c.estado === 'active') cuerpo.push(p(`Usuario: ${c.usuario} · Clase: ${c.clase}. Te enviamos las instrucciones de acceso a tu correo.`));
  if (c.estado === 'error' && c.error) cuerpo.push(p(c.error, 'aviso'));
  if (c.estado === 'sin_solicitar' || c.estado === 'error') {
    const faltaCorreo = !c.correo, faltaNombre = !c.nombre;
    cuerpo.push(el('ul', { class: 'requisitos' },
      el('li', { text: `Correo registrado: ${c.correo || 'falta (escríbenos por soporte)'}` }), el('li', { text: `Nombre legal: ${c.nombre || 'falta: complétalo en tu cuenta'}` })));
    const ok = el('input', { type: 'checkbox', id: `cis-${eid}` });
    cuerpo.push(el('p', { class: 'op' }, ok, el('label', { for: ok.id, text: 'Confirmo que este es mi nombre legal (como en mi documento de identidad) y que el correo es mío. Se usarán para darme de alta en Cisco.' })));
    const b = el('button', { type: 'button', class: 'btn main sm', text: 'Solicitar alta en Cisco', disabled: faltaCorreo || faltaNombre || null });
    b.addEventListener('click', async () => {
      if (!ok.checked) { aviso('Marca la confirmación para continuar.', true); return; }
      b.disabled = true;
      try { await client.rpc('cisco_solicita', { eid, confirmo: true }); aviso('Solicitud enviada. Administración te dará de alta y te escribirá por correo.'); client.api('cron/email', {}).catch(() => {}); await repinta(); }
      catch (e) { aviso(explica(e), true); b.disabled = false; }
    });
    cuerpo.push(b);
  }
  caja.append(el('details', { class: 'panel cisco-p' }, el('summary', {}, el('b', { text: vinculado ? 'Curso Cisco opcional (+200 Pz)' : 'Curso Cisco opcional' })), ...cuerpo));
}
