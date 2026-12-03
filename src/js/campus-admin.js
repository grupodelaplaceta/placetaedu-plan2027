// Panel de administracion. El servidor exige rol de administracion y segundo factor en cada cambio; aqui solo se pinta.
import { vistaCursoIa } from './campus-curso-ia.js';
const MFA = { codigo_incorrecto: 'Código incorrecto o ya usado.', bloqueado: 'Demasiados intentos. Espera 15 minutos.', not_configured: 'Falta MFA_SECRET_KEY en el servidor.',
  sin_configurar: 'Primero genera la clave.', forbidden: 'Tu cuenta no puede administrar.' };
const SECCIONES = { resumen: 'Resumen', usuarios: 'Usuarios', cursos: 'Cursos', cursoia: 'Curso con IA', centros: 'Centros', instructores: 'Instructores', matriculas: 'Matrículas y certificados', postbecas: 'PostBecas', cisco: 'Altas Cisco', avisos: 'Enviar aviso', correos: 'Correos', auditoria: 'Registro' };
let seccion = 'resumen';

export async function vistaAdmin(caja, ay) {
  if (!ay.client.session?.aal2) return segundoFactor(caja, ay);
  const { el, repinta } = ay;
  caja.append(el('div', { class: 'fila-q', role: 'group', 'aria-label': 'Secciones' }, ...Object.entries(SECCIONES).map(([k, t]) => {
    const b = el('button', { type: 'button', class: k === seccion ? 'btn main sm' : 'btn sm', 'aria-pressed': String(k === seccion), text: t });
    b.addEventListener('click', () => { seccion = k; repinta(); });
    return b;
  })));
  await VISTAS[seccion](caja, ay);
}

function segundoFactor(caja, { client, el, p, boton, aviso, repinta }) {
  const alta = el('div'), campo = el('input', { id: 'mfa-codigo', inputmode: 'numeric', autocomplete: 'one-time-code', maxlength: '6', pattern: '[0-9]{6}' });
  const pide = async (accion, codigo) => { try { return await client.mfa(accion, codigo); } catch (e) { aviso(MFA[e.message] || 'No se pudo completar. ¿Está aplicada la actualización de la base de datos?', true); return null; } };
  caja.append(el('div', { class: 'panel' }, el('h2', { text: 'Verificación en dos pasos' }),
    p('Para administrar necesitas un código de una app de autenticación (Google Authenticator, Microsoft Authenticator u otra).'),
    el('p', {}, boton('Es mi primera vez: generar clave', async () => {
      const r = await pide('iniciar'); if (!r) return;
      alta.replaceChildren(...(r.configurado ? [p('Ya tienes una clave configurada. Escribe el código de tu app.')]
        : [p('En tu app elige «Introducir clave de configuración» (basada en tiempo) y copia esta clave. No la compartas.'), el('p', {}, el('code', { text: r.clave.match(/.{1,4}/g).join(' ') })), el('p', {}, el('a', { href: r.enlace, class: 'btn sm', text: 'Abrir en la app de este dispositivo' }))]));
    })), alta, el('label', { for: 'mfa-codigo', text: 'Código de 6 cifras' }), campo,
    el('p', {}, boton('Verificar', async () => {
      if (!/^[0-9]{6}$/.test(campo.value)) { aviso('Escribe las 6 cifras.', true); return; }
      if (!(await pide('verificar', campo.value))) return;
      await client.sesion(); await repinta(); aviso('Verificado. El acceso de administración dura 1 hora.');
    }, 'btn main sm'))));
}

const fecha = (s) => (s ? new Date(s).toLocaleString('es-ES', { dateStyle: 'medium', timeStyle: 'short' }) : '—');
function tabla(el, cabeceras, filas) {
  return el('div', { class: 'panel' }, el('table', { class: 't' }, el('tr', {}, ...cabeceras.map((t) => el('th', { scope: 'col', text: t }))),
    ...filas.map((f) => el('tr', {}, ...f.map((c) => (typeof c === 'object' && c !== null ? el('td', {}, ...[].concat(c)) : el('td', { text: c ?? '—' })))))));
}
const TIPOS = { microcurso: 'Microcurso', curso: 'Curso', programa: 'Programa' };
const nombreFondo = (f) => `${f.nombre} ${f.curso} · ${f.minimo}-${f.maximo} Pz · disponible ${f.disponible} Pz${f.pago !== 'manual' ? ' · NO válido: pago automático' : !f.caduca ? ' · NO válido: sin caducidad' : ''}`;
// Accion con confirmacion y, si hace falta, motivo. Devuelve la funcion del boton.
const hacer = ({ client, repinta, aviso }, fn, args, pregunta) => async () => {
  if (pregunta && !window.confirm(pregunta)) return;
  await client.rpc(fn, args); await repinta(); aviso('Hecho.');
};
const conMotivo = ({ client, repinta, aviso }, fn, args, pregunta) => async () => {
  const motivo = window.prompt(pregunta)?.trim(); if (!motivo) return;
  await client.rpc(fn, { ...args, motivo }); await repinta(); aviso('Hecho.');
};

// Lista de asignados con «Quitar» y un desplegable para añadir. Con `persona`, lo elegido es el curso (destino) y la persona el elemento.
function asignaciones(ay, titulo, fn, destino, opciones, asignados, id, persona) {
  const { client, el, boton, aviso, repinta } = ay;
  const args = (v, asignar) => (persona ? { destino: v, elemento: persona, asignar } : { destino, elemento: v, asignar });
  const libres = opciones.filter(([v]) => !asignados.includes(v));
  const sel = el('select', { id }, ...libres.map(([v, t]) => el('option', { value: v, text: t })));
  return [el('h4', { text: titulo }),
    el('ul', {}, ...opciones.filter(([v]) => asignados.includes(v)).map(([v, t]) => el('li', {}, el('span', { text: `${t} ` }), boton('Quitar', hacer(ay, fn, args(v, false), `¿Quitar «${t}»?`))))),
    ...(libres.length ? [el('label', { for: id, class: 'vh', text: `Añadir a ${titulo.toLowerCase()}` }), sel, boton('Añadir', async () => { await client.rpc(fn, args(sel.value || libres[0][0], true)); await repinta(); aviso('Hecho.'); })] : [])];
}

const VISTAS = {
  cursoia: (caja, ay) => vistaCursoIa(caja, ay),
  async resumen(caja, { client, el }) {
    const [s] = await client.select('admin_stats');
    const datos = [['users', 'Personas'], ['courses', 'Cursos publicados'], ['active_enrollments', 'Matrículas activas'], ['instructors', 'Instructores'], ['cisco_pending', 'Altas Cisco pendientes'], ['cisco_errors', 'Altas con error'], ['exams_to_review', 'Exámenes por revisar']];
    caja.append(el('div', { class: 'stats' }, ...datos.map(([k, t]) => el('div', { class: 'stat s1' }, el('b', { text: String(s?.[k] ?? 0) }), el('span', { text: t })))));
  },
  async postbecas(caja, ay) {
    const { client, el, p, boton, aviso, repinta } = ay;
    let d;
    try { d = await client.api('postbecas'); } catch (e) { caja.append(p(e.message === 'not_configured' ? 'Falta configurar PostBecas en el servidor (clave y RESPONSABLE_DIP).' : `No se pudo consultar: ${e.detalle || e.message}`, 'aviso')); return; }
    const vales = await client.rpc('admin_vouchers').catch(() => []);
    caja.append(p('Al empezar un curso se reserva su máximo en el fondo; lo aprobado se envía el viernes siguiente y al acabar llega el resto al momento. Parte propia: hasta 300 Pz; con Cisco, 200 Pz más. Cada curso necesita su propio fondo, de pago manual y con caducidad.', 'mut'));
    caja.append(el('div', { class: 'panel' }, el('h2', { text: 'Pagos automáticos' }),
      p(d.auto ? `Activados por ${d.auto.nombre}. Firma la persona responsable. Si una matrícula se cancela y pasa 60 días sin actividad, se da de baja en el fondo (lo ya pagado no se reclama).` : 'Desactivados: no se reserva ni se paga nada.'),
      boton(d.auto ? 'Desactivar' : 'Activar', async () => {
        if (!d.auto && !window.confirm('Se reservará y pagará automáticamente según las reglas, sin pedir confirmación. El dinero pagado no se recupera. ¿Activar?')) return;
        try { await client.api('postbecas', { accion: 'auto', activo: !d.auto }); await repinta(); aviso(d.auto ? 'Pagos desactivados. Lo ya programado en Placeta One se pagará igualmente.' : 'Pagos activados.'); } catch (e) { aviso(`No se pudo: ${e.detalle || e.message}`, true); }
      }, d.auto ? 'btn sm' : 'btn main sm')));
    if (!d.fondos.length) caja.append(p('No hay fondos PostBecas abiertos. Créalos en Placeta One.', 'aviso'));
    if (!d.matriculas.length) { caja.append(p('Todavía no hay matrículas en cursos con fondo.')); return; }
    caja.append(tabla(el, ['Persona', 'Curso', 'Partes aprobadas', 'Pagado / preparado / máximo (Pz)', 'Estado', 'Acción'], d.matriculas.map((m) => {
      const vale = vales.find((v) => v.enrollment_id === m.enrollment_id);
      const estado = vale?.estado === 'caducado' && !m.estado ? 'Voucher caducado' : m.estado === 'baja' ? 'Baja en el fondo' : m.cancelada ? 'Matrícula cancelada' : !m.listo ? 'Falta PlacetaID o cuenta (la Joven, en cursos de Placeta Joven)' : m.estado === 'rechazada' ? `Rechazada: ${m.detalle || ''}`
        : m.estado === 'pendiente' ? 'Sin confirmar: se repetirá' : !m.estado ? 'Sin reservar' : Number(m.programado) > 0 ? `Se envía el ${new Date(m.fecha).toLocaleDateString('es-ES')}` : m.aprobados === m.modulos && Number(m.pagado) >= Number(m.ganado) ? 'Pagada' : 'En curso';
      const confirmar = m.cisco && !m.cisco_ok && !m.cancelada ? boton('Confirmar Cisco superado', hacer(ay, 'admin_cisco_passed', { eid: m.enrollment_id }, `¿Confirmas que ${m.student} ha superado «${m.course}» en Cisco? Compruébalo antes en Cisco.`)) : null;
      const repetir = d.auto && m.listo && m.estado !== 'baja' ? boton('Sincronizar', async () => {
        try { await client.api('postbecas', { accion: 'sincronizar', matricula: m.enrollment_id }); await repinta(); aviso('Al día con Placeta One.'); }
        catch (e) { await repinta(); aviso(e.message === 'sin_confirmar' ? 'No hay confirmación del banco. Se repetirá sin duplicar.' : `No se ha podido: ${e.detalle || e.message}`, true); }
      }) : null;
      return [m.student, m.course, `${m.aprobados} de ${m.modulos}`, `${m.pagado} / ${m.programado} / ${m.maximo}`, estado, [confirmar, repetir].filter(Boolean)];
    })));
  },
  async usuarios(caja, ay) {
    const { client, el, boton, yo } = ay, [us, jovenes] = await Promise.all([client.rpc('admin_users'), client.rpc('admin_placeta_joven')]);
    caja.append(tabla(el, ['Nombre', 'Correo', 'Roles', 'Estado', 'Acciones'], us.map((u) => {
      const rol = (r, t) => (u.roles.includes(r) ? boton(`Quitar ${t}`, hacer(ay, 'admin_revoke_role', { uid: u.id, r }, `¿Quitar el rol de ${t} a ${u.name}?`)) : boton(`Hacer ${t}`, hacer(ay, 'admin_grant_role', { uid: u.id, r }, `¿Dar el rol de ${t} a ${u.name}?`)));
      const estado = u.id === yo.id ? null : u.status === 'active' ? boton('Suspender', conMotivo(ay, 'admin_set_user_status', { uid: u.id, st: 'suspended' }, `Motivo para suspender a ${u.name}:`)) : boton('Reactivar', hacer(ay, 'admin_set_user_status', { uid: u.id, st: 'active', motivo: null }));
      return [u.name, u.email, u.roles.join(', '), u.status === 'active' ? 'Activa' : 'Suspendida', [boton(jovenes.includes(u.id) ? 'Quitar Placeta Joven' : 'Marcar Placeta Joven', hacer(ay, 'admin_set_placeta_joven', { uid: u.id, activo: !jovenes.includes(u.id) })), rol('instructor', 'instructor'), u.id === yo.id ? null : rol('admin', 'administración'), estado].filter(Boolean)];
    })));
  },
  async cursos(caja, ay) {
    const { client, el, p, boton, aviso, repinta } = ay;
    const [cs, asignados, banco, tipos] = await Promise.all([client.select('courses', 'select=id,title,modality,status&order=title'),
      client.rpc('admin_course_funds').catch(() => null), client.api('postbecas').catch(() => null), client.rpc('admin_course_types').catch(() => null)]);
    const E = { draft: 'Borrador', published: 'Publicado', archived: 'Archivado' };
    caja.append(tabla(el, ['Curso', 'Modalidad', 'Estado', 'Cambiar a'], cs.map((c) => [c.title, c.modality, E[c.status],
      Object.keys(E).filter((k) => k !== c.status).map((st) => boton(E[st], hacer(ay, 'admin_set_course_status', { cid: c.id, st }, `¿Cambiar «${c.title}» a ${E[st]}?`)))])));
    caja.append(p('Solo dan PostBeca los cursos con fondo. Parte propia: hasta 300 Pz, repartidos entre módulos y examen final. Si el curso incluye Cisco: 200 Pz más (hasta 500 Pz).', 'mut'));
    caja.append(el('h2', { text: 'Fondo PostBecas de cada curso' }));
    if (!asignados) { caja.append(p('Falta actualizar la base de datos para guardar fondos.', 'aviso')); return; }
    if (!banco) caja.append(p('No se pueden consultar los fondos de Placeta One: revisa la clave de PostBecas en el servidor.', 'aviso'));
    for (const c of cs) {
      const actual = asignados.find((a) => a.course_id === c.id), fondos = banco?.fondos || [];
      const opciones = [['', 'Sin fondo'], ...fondos.map((f) => [f.id, nombreFondo(f)])];
      if (actual && !fondos.some((f) => f.id === actual.fondo)) opciones.push([actual.fondo, `Fondo guardado, no disponible ahora (${actual.fondo.slice(0, 8)})`]);
      const fondo = el('select', { id: `fo-${c.id}` }, ...opciones.map(([v, t]) => el('option', { value: v, text: t })));
      fondo.value = actual?.fondo || '';
      const cisco = c.modality === 'cisco', importe = el('input', { id: `fi-${c.id}`, type: 'number', min: '0.01', max: '300', step: '0.01', value: actual?.importe ?? '300' });
      const tipo = el('select', { id: `ti-${c.id}` }, ...Object.entries(TIPOS).map(([v, t]) => el('option', { value: v, text: t })));
      tipo.value = tipos?.find((t) => t.course_id === c.id)?.tipo || 'curso';
      tipo.addEventListener('change', hacer(ay, 'admin_set_course_type', { cid: c.id, get nuevo() { return tipo.value; } }));
      caja.append(el('section', { class: 'panel' }, el('h3', { text: c.title }), ...(tipos ? [el('label', { for: tipo.id, text: 'Tipo' }), tipo] : []), el('label', { for: fondo.id, text: 'Fondo' }), fondo,
        el('label', { for: importe.id, text: cisco ? 'Parte propia en Pz (máximo 300; Cisco suma 200 aparte)' : 'PostBeca total del curso en Pz (máximo 300)' }), importe,
        boton('Guardar fondo', async () => {
          const n = Number(importe.value) || null;
          if (fondo.value && !(n > 0 && n <= 300)) { aviso('El importe debe estar entre 0 y 300 Pz.', true); return; }
          const f = banco?.fondos.find((x) => x.id === fondo.value);
          const total = n + (cisco ? 200 : 0);
          if (f && (total < Number(f.minimo) || total > Number(f.maximo))) { aviso(`Ese fondo admite entre ${f.minimo} y ${f.maximo} Pz por persona.`, true); return; }
          try { await client.rpc('admin_set_course_fund', { cid: c.id, nuevo_fondo: fondo.value || null, nuevo_importe: n }); } catch { aviso('No se pudo guardar. Revisa el importe y que el fondo no sea de otro curso.', true); return; }
          await repinta(); aviso('Fondo del curso guardado.');
        }, 'btn main sm')));
    }
  },
  async centros(caja, ay) {
    const { client, el, p, boton, aviso, repinta } = ay;
    const [centros, us, cs] = await Promise.all([client.rpc('admin_centers'), client.rpc('admin_users'), client.select('courses', 'select=id,title&order=title')]);
    const nombre = el('input', { id: 'ce-nombre', maxlength: '160' });
    caja.append(el('div', { class: 'panel' }, el('label', { for: 'ce-nombre', text: 'Nuevo centro adscrito' }), nombre, boton('Dar de alta', async () => {
      if (nombre.value.trim().length < 2) { aviso('Escribe el nombre del centro.', true); return; }
      await client.rpc('admin_create_center', { nombre: nombre.value.trim() }); await repinta(); aviso('Centro creado.');
    }, 'btn main sm')));
    if (!centros.length) caja.append(p('Todavía no hay centros adscritos.', 'mut'));
    const profes = us.filter((u) => u.roles.includes('instructor'));
    for (const c of centros) {
      caja.append(el('section', { class: 'panel' }, el('h3', { text: `${c.name}${c.active ? '' : ' (desactivado)'}` }),
        boton(c.active ? 'Desactivar centro' : 'Reactivar centro', hacer(ay, 'admin_set_center_active', { centro: c.id, activo: !c.active }, c.active ? `¿Desactivar «${c.name}»? Sus instructores perderán el acceso a los grupos.` : null)),
        ...asignaciones(ay, 'Instructores del centro', 'admin_center_instructor', c.id, profes.map((u) => [u.id, `${u.name} (${u.email || 'sin correo'})`]), c.instructors, `ce-i-${c.id}`),
        ...asignaciones(ay, 'Cursos que puede impartir', 'admin_center_course', c.id, cs.map((x) => [x.id, x.title]), c.courses, `ce-c-${c.id}`)));
    }
  },
  async instructores(caja, ay) {
    const { client, el, p } = ay;
    const [asig, us, cs] = await Promise.all([client.rpc('admin_course_instructors'), client.rpc('admin_users'), client.select('courses', 'select=id,title&order=title')]);
    const profes = us.filter((u) => u.roles.includes('instructor'));
    caja.append(p('Instructores de la plataforma asignados a cursos sueltos. Para añadir a alguien, dale antes el rol de instructor en «Usuarios».', 'mut'));
    if (!profes.length) caja.append(p('Todavía no hay instructores.'));
    for (const u of profes) caja.append(el('section', { class: 'panel' }, el('h3', { text: u.name }),
      ...asignaciones(ay, 'Cursos asignados', 'admin_course_instructor', null, cs.map((x) => [x.id, x.title]), asig.filter((a) => a.user_id === u.id).map((a) => a.course_id), `in-${u.id}`, u.id)));
  },
  async matriculas(caja, ay) {
    const { client, el, p, boton } = ay, ms = await client.rpc('admin_enrollments');
    if (!ms.length) { caja.append(p('Todavía no hay matrículas.')); return; }
    caja.append(p('El certificado solo puede emitirse si la persona ha superado el curso. Lleva firma y se envía por correo: revísalo antes.', 'mut'),
      tabla(el, ['Persona', 'Curso', 'Estado', 'Certificado', 'Acciones'], ms.map((m) => [`${m.student} (${m.email || 'sin correo'})`, m.course, m.status, m.code ? `${m.code}${m.revoked ? ' (revocado)' : ''}` : m.passed ? 'Superado, sin emitir' : '—',
        [!m.certificate_id && m.passed && m.status !== 'cancelled' ? boton('Emitir certificado', hacer(ay, 'issue_certificate', { eid: m.id }, `¿Emitir el certificado de ${m.student} para «${m.course}»?`), 'btn main sm') : null,
          m.certificate_id && !m.revoked ? boton('Revocar', conMotivo(ay, 'admin_revoke_certificate', { cid: m.certificate_id }, 'Motivo de la revocación (se enviará a la persona):')) : null,
          m.status !== 'cancelled' && !m.certificate_id ? boton('Cancelar matrícula', conMotivo(ay, 'admin_cancel_enrollment', { eid: m.id }, 'Motivo de la cancelación (se enviará a la persona):')) : null].filter(Boolean)])));
  },
  async cisco(caja, ay) {
    const { client, el, p, boton } = ay, cola = await client.select('cisco_queue', 'status=neq.active&order=requested_at');
    if (!cola.length) { caja.append(p('No hay altas pendientes.')); return; }
    const manda = (c, nuevo, extra) => hacer(ay, 'staff_cisco_update', { eid: c.enrollment_id, nuevo, usuario: null, clase: null, mensaje: null, ...extra });
    caja.append(tabla(el, ['Persona', 'Curso', 'Estado', 'Acciones'], cola.map((c) => [`${c.student} (${c.email || 'sin correo'})`, c.course_title, c.error_message ? `Error: ${c.error_message}` : 'Pendiente', [
      boton('Dar de alta', async () => { const usuario = window.prompt('Usuario en Cisco Networking Academy:', c.email || '')?.trim(); const clase = usuario && window.prompt('Clase:')?.trim(); if (clase) await manda(c, 'active', { usuario, clase })(); }, 'btn main sm'),
      boton('Marcar error', async () => { const mensaje = window.prompt('Motivo (se enviará a la persona):')?.trim(); if (mensaje) await manda(c, 'error', { mensaje })(); })]])));
  },
  async avisos(caja, { client, el, boton, aviso }) {
    const titulo = el('input', { id: 'av-titulo', maxlength: '200' }), texto = el('textarea', { id: 'av-texto', rows: '4', maxlength: '1000' });
    const cursos = await client.select('courses', 'select=id,title&order=title');
    const destino = el('select', { id: 'av-curso' }, el('option', { value: '', text: 'Todas las cuentas activas' }), ...cursos.map((c) => el('option', { value: c.id, text: `Alumnado de ${c.title}` })));
    caja.append(el('div', { class: 'panel' }, el('p', { class: 'mut', text: 'Solo para avisos sobre cursos o cuentas. Para promociones usa «Correos» y el tipo promocional.' }), el('label', { for: 'av-curso', text: 'Destinatarios' }), destino, el('label', { for: 'av-titulo', text: 'Título' }), titulo, el('label', { for: 'av-texto', text: 'Mensaje' }), texto,
      boton('Enviar aviso', async () => {
        if (titulo.value.trim().length < 3 || texto.value.trim().length < 3) { aviso('Escribe el título y el mensaje.', true); return; }
        if (!window.confirm('¿Enviar este aviso a los destinatarios elegidos?')) return;
        const n = await client.rpc('admin_broadcast', { titulo: titulo.value.trim(), texto: texto.value.trim(), curso: destino.value || null, grupo: null });
        titulo.value = ''; texto.value = ''; aviso(`Aviso enviado a ${n} persona(s).`);
        client.api('cron/email', {}).catch(() => {});
      }, 'btn main sm')));
    caja.append(el('div', { class: 'panel' }, el('h2', { text: 'Correos pendientes' }), el('p', { class: 'mut', text: 'Los avisos se envían también por correo. Aquí puedes forzar el envío y ver si falla.' }),
      boton('Enviar correos pendientes', async () => {
        try {
          const r = await client.api('cron/email', {});
          aviso(`Enviados: ${r.enviados}. Fallidos: ${r.fallidos}. Aplazados: ${r.aplazados}.${r.motivo ? ` Motivo: ${r.motivo}` : ''}`, Boolean(r.motivo || r.fallidos));
        } catch (e) { aviso(`No se pueden enviar correos: ${e.detalle || e.message}`, true); }
      })));
  },
  async correos(caja, { client, el, p, boton, aviso, repinta }) {
    const [us, cs, centros] = await Promise.all([client.rpc('admin_users'), client.select('courses', 'select=id,title&order=title'), client.rpc('admin_center_contacts')]);
    const campo = (id, rotulo, control) => [el('label', { for: id, text: rotulo }), control];
    const opciones = (id, pares) => el('select', { id }, ...pares.map(([v, t]) => el('option', { value: v, text: t })));
    const listas = { persona: us.filter((u) => u.email).map((u) => [u.id, `${u.name} (${u.email})${u.roles.includes('instructor') ? ' · instructor' : ''}`]),
      curso: cs.map((c) => [c.id, c.title]), centro: centros.map((c) => [c.id, c.name]) };
    const destino = opciones('co-destino', [['persona', 'Una persona (alumno o instructor)'], ['instructores', 'Todos los instructores'], ['curso', 'Alumnado de un curso'], ['centro', 'Un centro colaborador'], ['todos', 'Todas las cuentas activas']]);
    const hueco = el('div', {}), tipo = opciones('co-tipo', [['no', 'De servicio (sobre cursos o la cuenta)'], ['si', 'Promocional (solo a quien activó las novedades)']]);
    const asunto = el('input', { id: 'co-asunto', maxlength: '150' }), texto = el('textarea', { id: 'co-texto', rows: '8', maxlength: '4000' });
    let elemento = null;
    const cambia = () => { const l = listas[destino.value]; elemento = l ? opciones('co-elemento', l) : null; hueco.replaceChildren(...(l ? campo('co-elemento', 'Destinatario', elemento) : [])); };
    destino.addEventListener('change', cambia); cambia();
    caja.append(el('div', { class: 'panel' }, el('h2', { text: 'Escribir un correo' }), ...campo('co-destino', 'Enviar a', destino), hueco, ...campo('co-tipo', 'Tipo', tipo),
      p('No uses «De servicio» para publicidad: la ley exige consentimiento y baja en las comunicaciones promocionales.', 'mut'),
      ...campo('co-asunto', 'Asunto', asunto), ...campo('co-texto', 'Mensaje', texto),
      boton('Enviar correo', async () => {
        if (asunto.value.trim().length < 3 || texto.value.trim().length < 3) { aviso('Escribe el asunto y el mensaje.', true); return; }
        if (elemento && !elemento.value) { aviso('No hay destinatario que elegir.', true); return; }
        if (!window.confirm('¿Enviar este correo a los destinatarios elegidos?')) return;
        const n = await client.rpc('admin_send_mail', { destino: destino.value, elemento: elemento ? elemento.value : null, asunto: asunto.value.trim(), texto: texto.value.trim(), comercial: tipo.value === 'si' });
        if (!n) { aviso('Nadie cumple las condiciones: revisa el correo del destinatario o su consentimiento.', true); return; }
        asunto.value = ''; texto.value = ''; aviso(`Correo preparado para ${n} destinatario(s).`);
        client.api('cron/email', {}).catch(() => {});
      }, 'btn main sm')));
    if (centros.length) caja.append(el('div', { class: 'panel' }, el('h2', { text: 'Correo de los centros' }), p('Los mensajes de servicio a un centro llegan a este correo y a sus instructores.', 'mut'),
      ...centros.map((c) => {
        const entrada = el('input', { id: `co-c-${c.id}`, type: 'email', value: c.contact_email || '' });
        return el('div', {}, ...campo(`co-c-${c.id}`, c.name, entrada), boton('Guardar', async () => { await client.rpc('admin_set_center_contact', { centro: c.id, correo: entrada.value.trim() }); await repinta(); aviso('Correo guardado.'); }));
      })));
  },
  async auditoria(caja, { client, el, p }) {
    const [filas, us] = await Promise.all([client.select('audit_log', 'select=at,action,entity,entity_id,actor_id&order=at.desc&limit=100'), client.rpc('admin_users')]);
    if (!filas.length) { caja.append(p('Sin actividad registrada.')); return; }
    caja.append(tabla(el, ['Fecha', 'Quién', 'Acción', 'Sobre'], filas.map((f) => [fecha(f.at), us.find((u) => u.id === f.actor_id)?.name || 'Sistema', f.action, f.entity])));
  }
};
