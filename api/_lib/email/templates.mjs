// Plantillas de correo con el diseno de marca: colores planos (sin degradados), tablas y estilos en linea
// para que se vean igual en Gmail, Outlook y moviles. Siempre en modo claro. Todo dato dinamico se escapa.
export const h = (s) => String(s ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;').replace(/'/g, '&#39;');
const C = { ink: '#1b0a5e', deep: '#260f5f', peri: '#6c75ff', bg: '#f1f0ff', soft: '#e4e5ff', mute: '#55517a', ok: '#1d7a4f', bad: '#b01c1c' };
const SANS = "'Plus Jakarta Sans',Arial,Helvetica,sans-serif", DISP = "Sora,'Plus Jakarta Sans',Arial,Helvetica,sans-serif";
const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
export const fechaLarga = (iso) => { const [y, m, d] = String(iso).slice(0, 10).split('-').map(Number); return `${d} de ${MESES[m - 1]} de ${y}`; };
const nombre1 = (n) => String(n || '').trim().split(/\s+/)[0] || 'hola';
const num = (n) => String(Math.round(Number(n) * 100) / 100).replace('.', ',');
const site = (d) => String(d.site || '').replace(/\/$/, '');

function boton(texto, url) {
  return `<table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr><td bgcolor="${C.peri}" style="border-radius:14px"><a href="${h(url)}" style="display:inline-block;padding:14px 26px;font:700 16px ${SANS};color:#120845;text-decoration:none;border-radius:14px">${h(texto)}</a></td></tr></table>`;
}
function filas(pares) {
  return `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:18px 0">${pares.filter(Boolean).map(([k, v], i) => `<tr><td bgcolor="${i % 2 ? '#ffffff' : C.soft}" style="padding:10px 14px;font:600 14px ${SANS};color:${C.mute};width:38%;border-radius:10px 0 0 10px">${h(k)}</td><td bgcolor="${i % 2 ? '#ffffff' : C.soft}" style="padding:10px 14px;font:700 15px ${SANS};color:${C.ink};border-radius:0 10px 10px 0">${h(v)}</td></tr>`).join('')}</table>`;
}
export const p = (t) => `<p style="margin:0 0 16px;font:400 16px/1.6 ${SANS};color:${C.ink}">${t}</p>`;

export function layout({ titulo, subtitulo, preheader, cuerpo, cta, pieExtra, d }) {
  const s = site(d);
  return `<!DOCTYPE html>
<html lang="es"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="color-scheme" content="light"><meta name="supported-color-schemes" content="light"><title>${h(titulo)}</title>
<style>@media only screen and (max-width:620px){.w{width:100%!important}.p{padding:22px 20px!important}.t{font-size:24px!important}}</style></head>
<body style="margin:0;padding:0;background:${C.bg}">
<div style="display:none;max-height:0;overflow:hidden;opacity:0;color:${C.bg}">${h(preheader || '')}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" bgcolor="${C.bg}"><tr><td align="center" style="padding:24px 12px">
<table role="presentation" class="w" width="600" cellpadding="0" cellspacing="0" border="0" style="width:600px;max-width:100%">
<tr><td bgcolor="#ffffff" class="p" style="padding:20px 32px;border-radius:20px 20px 0 0"><a href="${h(s)}"><img src="${h(s)}/img/logo.png" width="180" height="54" alt="PlacetaEDU, programa de aprendizaje del mundo digital" style="display:block;border:0;height:auto"></a></td></tr>
<tr><td bgcolor="${C.deep}" class="p" style="padding:30px 32px"><h1 class="t" style="margin:0;font:800 30px/1.15 ${DISP};color:#ffffff">${h(titulo)}</h1>${subtitulo ? `<p style="margin:10px 0 0;font:400 16px/1.5 ${SANS};color:#d9d6ff">${h(subtitulo)}</p>` : ''}</td></tr>
<tr><td bgcolor="#ffffff" class="p" style="padding:30px 32px 12px">${cuerpo}</td></tr>
${cta ? `<tr><td bgcolor="#ffffff" class="p" style="padding:6px 32px 34px">${boton(cta[0], cta[1])}</td></tr>` : ''}
<tr><td bgcolor="${C.soft}" class="p" style="padding:22px 32px;border-radius:0 0 20px 20px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0"><tr><td width="64" valign="top"><img src="${h(s)}/img/seal.png" width="52" height="53" alt="Grupo de La Placeta" style="display:block;border:0"></td><td valign="top" style="font:400 13px/1.5 ${SANS};color:${C.mute}"><b style="color:${C.ink}">PlacetaEDU</b> · Departamento de Educación de Grupo de La Placeta.<br>${pieExtra ? pieExtra + '<br>' : ''}<a href="${h(s)}/legal/privacidad.html" style="color:${C.mute}">Privacidad</a> · <a href="${h(s)}/legal/condiciones.html" style="color:${C.mute}">Condiciones</a> · <a href="${h(s)}/ayuda/index.html" style="color:${C.mute}">Ayuda</a></td></tr></table></td></tr>
</table></td></tr></table></body></html>`;
}
const texto = (lineas) => lineas.filter((x) => x !== null && x !== undefined && x !== false).join('\n');

/* 1. Recordatorio por inactividad (cada 10 dias, aplazable) */
export function recordatorio(d) {
  const pct = d.total ? Math.round((d.hechas * 100) / d.total) : 0;
  const url = d.urlCurso || `${site(d)}/acceder.html`;
  const prog = d.hechas > 0 ? `Llevas ${d.hechas} de ${d.total} unidades (${pct} %), así que ya tienes una parte importante hecha.` : 'Todavía no has empezado: la primera unidad te llevará solo unos minutos.';
  const sig = d.siguiente ? `Tu siguiente unidad es «${d.siguiente}».` : '';
  const plazo = d.plazo ? `Ojo: «${d.plazo.titulo}» vence el ${fechaLarga(d.plazo.fecha)}.` : '';
  const baja = d.urlBaja ? `Te enviamos este recordatorio porque tienes un curso en marcha. <a href="${h(d.urlBaja)}" style="color:${C.mute}">Dejar de recibir recordatorios</a>.` : '';
  const html = layout({ d, titulo: `Te esperamos en «${d.curso}»`, subtitulo: `Llevas ${d.dias} días sin entrar`, preheader: `${prog} Retómalo cuando puedas.`, pieExtra: baja,
    cuerpo: p(`Hola, ${h(nombre1(d.nombre))}:`) + p(`Hace ${h(d.dias)} días que no avanzas en <b>«${h(d.curso)}»</b>. ${h(prog)}`) + (d.total ? `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:0 0 18px"><tr><td bgcolor="${C.soft}" style="border-radius:8px;height:12px;font-size:0;line-height:0"><table role="presentation" width="${Math.max(pct, 3)}%" cellpadding="0" cellspacing="0" border="0"><tr><td bgcolor="${C.ink}" style="border-radius:8px;height:12px;font-size:0;line-height:0">&nbsp;</td></tr></table></td></tr></table>` : '') + (sig ? p(h(sig)) : '') + (plazo ? p(`<b>${h(plazo)}</b>`) : '') + p('Puedes continuar justo donde lo dejaste.'),
    cta: ['Continuar el curso', url] });
  return { subject: `Sigues con «${d.curso}»: te esperamos`, html,
    text: texto([`Hola, ${nombre1(d.nombre)}:`, '', `Hace ${d.dias} días que no avanzas en «${d.curso}». ${prog}`, sig || null, plazo || null, '', `Continuar el curso: ${url}`, '', '--', 'PlacetaEDU · Departamento de Educación de Grupo de La Placeta', d.urlBaja ? `Dejar de recibir recordatorios: ${d.urlBaja}` : null]),
    headers: d.urlBaja ? { 'List-Unsubscribe': `<${d.urlBaja}>`, 'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click' } : {} };
}

/* 2. Certificado emitido (el PDF se adjunta al enviar) */
export function certificado(d) {
  const url = `${site(d)}/acceder.html`;
  const cisco = d.cisco ? p('Este curso se ha preparado con Cisco Networking Academy. El certificado de Cisco, si procede, lo expide Cisco bajo sus propias condiciones.') : '';
  const html = layout({ d, titulo: `¡Enhorabuena, ${nombre1(d.nombre)}!`, subtitulo: `Has superado «${d.curso}»`, preheader: `Tu certificado en PDF va adjunto. Código ${d.codigo}.`,
    cuerpo: p(`Has superado el curso con una calificación final de <b>${h(num(d.nota))} sobre 100</b> (nota mínima: ${h(num(d.minimo))}).`) + p('Te adjuntamos tu certificado en PDF, firmado por Mikel Alegre Marcos, presidente de Grupo de La Placeta.') +
      filas([['Curso', d.curso], ['Calificación final', `${num(d.nota)} sobre 100`], ['Código de verificación', d.codigo], d.entidad ? ['En colaboración con', d.entidad] : null, ['Expedido el', fechaLarga(d.fecha)]]) +
      p('Puedes volver a descargarlo siempre que quieras desde tu campus.') + cisco,
    cta: ['Ir a mi campus', url] });
  return { subject: `Tu certificado de «${d.curso}» ya está disponible`, html, attachmentName: `certificado-${d.codigo}.pdf`,
    text: texto([`¡Enhorabuena, ${nombre1(d.nombre)}!`, '', `Has superado «${d.curso}» con una calificación final de ${num(d.nota)} sobre 100 (nota mínima: ${num(d.minimo)}).`, 'Adjuntamos tu certificado en PDF, firmado por Mikel Alegre Marcos, presidente de Grupo de La Placeta.', `Código de verificación: ${d.codigo}`, d.entidad ? `En colaboración con ${d.entidad}` : null, d.cisco ? 'El certificado de Cisco, si procede, lo expide Cisco bajo sus propias condiciones.' : null, '', `Tu campus: ${url}`, '', '--', 'PlacetaEDU · Departamento de Educación de Grupo de La Placeta']) };
}

/* 3. Alta en Cisco Networking Academy (la registra un administrador) */
export function ciscoAlta(d) {
  const html = layout({ d, titulo: 'Tu alta en Cisco está lista', subtitulo: `«${d.curso}»`, preheader: `Usuario ${d.usuario} · Clase ${d.clase}`,
    cuerpo: p(`Hola, ${h(nombre1(d.nombre))}:`) + p('El equipo de PlacetaEDU ha completado tu alta en <b>Cisco Networking Academy</b>. Estos son tus datos:') +
      filas([['Usuario', d.usuario], ['Clase', d.clase], ['Curso', d.curso], ['Alta realizada el', fechaLarga(d.fecha)]]) +
      p('Accede a Cisco Networking Academy con ese usuario. Si algún dato no coincide, responde a este correo y lo revisamos.'),
    cta: ['Abrir Cisco Networking Academy', 'https://www.netacad.com'] });
  return { subject: `Tu alta en Cisco Networking Academy está lista: «${d.curso}»`, html,
    text: texto([`Hola, ${nombre1(d.nombre)}:`, '', 'El equipo de PlacetaEDU ha completado tu alta en Cisco Networking Academy.', `Usuario: ${d.usuario}`, `Clase: ${d.clase}`, `Curso: ${d.curso}`, `Alta realizada el: ${fechaLarga(d.fecha)}`, '', 'Accede en https://www.netacad.com. Si algún dato no coincide, responde a este correo.', '', '--', 'PlacetaEDU · Departamento de Educación de Grupo de La Placeta']) };
}

/* 4. Calificacion final de modulo (automatica o manual segun el curso) */
export function notasModulo(d) {
  const ok = Number(d.nota) >= Number(d.minimo), url = `${site(d)}/acceder.html`;
  const modo = d.modo === 'manual' ? `Calificado por ${d.instructor || 'tu instructor'}.` : 'Calculada automáticamente con el peso de cada actividad.';
  const tabla = (d.actividades || []).length ? `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:6px 0 18px"><tr><td style="padding:8px 14px;font:700 13px ${SANS};color:${C.mute}">Actividad</td><td align="right" style="padding:8px 14px;font:700 13px ${SANS};color:${C.mute}">Peso</td><td align="right" style="padding:8px 14px;font:700 13px ${SANS};color:${C.mute}">Nota</td></tr>${d.actividades.map((a, i) => `<tr><td bgcolor="${i % 2 ? '#ffffff' : C.soft}" style="padding:10px 14px;font:600 14px ${SANS};color:${C.ink};border-radius:10px 0 0 10px">${h(a.titulo)}</td><td bgcolor="${i % 2 ? '#ffffff' : C.soft}" align="right" style="padding:10px 14px;font:400 14px ${SANS};color:${C.mute}">${h(num(a.peso))} %</td><td bgcolor="${i % 2 ? '#ffffff' : C.soft}" align="right" style="padding:10px 14px;font:700 14px ${SANS};color:${C.ink};border-radius:0 10px 10px 0">${a.nota == null ? '—' : h(num(a.nota))}</td></tr>`).join('')}</table>` : '';
  const html = layout({ d, titulo: 'Ya tienes la nota del módulo', subtitulo: `«${d.modulo}» · «${d.curso}»`, preheader: `Tu nota: ${num(d.nota)} sobre 100 (${ok ? 'aprobado' : 'por debajo del mínimo'}).`,
    cuerpo: p(`Hola, ${h(nombre1(d.nombre))}:`) + `<table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin:0 0 14px"><tr><td bgcolor="${ok ? C.ok : C.bad}" style="border-radius:16px;padding:14px 22px;font:800 34px ${DISP};color:#ffffff">${h(num(d.nota))}<span style="font:600 15px ${SANS}"> / 100</span></td></tr></table>` +
      p(`<b>${ok ? 'Módulo aprobado' : 'No alcanzas el mínimo'}</b> (nota mínima del curso: ${h(num(d.minimo))}). ${h(modo)}`) + tabla +
      (d.comentario ? `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:0 0 18px"><tr><td bgcolor="${C.soft}" style="border-radius:12px;padding:14px 18px;font:italic 400 15px/1.5 ${SANS};color:${C.ink}">«${h(d.comentario)}»</td></tr></table>` : '') +
      p(ok ? 'Sigue así: el siguiente módulo te espera.' : 'Repasa el módulo y consulta con tu instructor cómo mejorar la nota.'),
    cta: ['Ver mis calificaciones', url] });
  return { subject: `Notas finales del módulo «${d.modulo}» · ${d.curso}`, html,
    text: texto([`Hola, ${nombre1(d.nombre)}:`, '', `Nota del módulo «${d.modulo}» (${d.curso}): ${num(d.nota)} sobre 100.`, ok ? 'Módulo aprobado.' : `No alcanzas el mínimo (${num(d.minimo)}).`, modo, '', ...(d.actividades || []).map((a) => `- ${a.titulo}: ${a.nota == null ? '—' : num(a.nota)} (peso ${num(a.peso)} %)`), d.comentario ? `\nComentario: ${d.comentario}` : null, '', `Tus calificaciones: ${url}`, '', '--', 'PlacetaEDU · Departamento de Educación de Grupo de La Placeta']) };
}

/* 5. Cualquier aviso del campus (comunicados, PostBecas, matriculas...) */
export function avisoCampus(d) {
  const titulo = String(d.titulo || 'Tienes un aviso').replace(/\s+/g, ' ').trim(), url = `${site(d)}/campus.html#avisos`;
  const parrafos = String(d.texto || '').split(/\r?\n+/).map((x) => x.trim()).filter(Boolean);
  const html = layout({ d, titulo, subtitulo: 'Aviso de tu campus', preheader: parrafos[0] || titulo,
    cuerpo: p(`Hola, ${h(nombre1(d.nombre))}:`) + parrafos.map((x) => p(h(x))).join(''), cta: ['Ver mis avisos', url] });
  return { subject: `${titulo} · PlacetaEDU`, html,
    text: texto([`Hola, ${nombre1(d.nombre)}:`, '', titulo, '', ...parrafos, '', `Tus avisos: ${url}`, '', '--', 'PlacetaEDU · Departamento de Educación de Grupo de La Placeta']) };
}

export const PLANTILLAS = { recordatorio, certificado, cisco_alta: ciscoAlta, notas_modulo: notasModulo, aviso: avisoCampus };
export function render(plantilla, datos) {
  const f = PLANTILLAS[plantilla]; if (!f) throw new Error('Plantilla desconocida: ' + plantilla);
  return f(datos);
}
