// Panel de administracion de demostracion (datos ficticios, en memoria). Construye el DOM con textContent (DEVAI Art. 12).
// En la plataforma real cada accion llama a una funcion admin_* de Supabase que exige rol admin + MFA y escribe en audit_log.
(function () {
  'use strict';
  var $ = function (s, r) { return (r || document).querySelector(s); };
  var $$ = function (s, r) { return Array.prototype.slice.call((r || document).querySelectorAll(s)); };
  function el(tag, cls, txt) { var e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; }
  var tt;
  function toast(m) { var t = $('#toast'); if (!t) return; t.textContent = m; t.classList.add('on'); clearTimeout(tt); tt = setTimeout(function () { t.classList.remove('on'); }, 3400); }
  function limpia(n) { while (n.firstChild) n.removeChild(n.firstChild); }

  /* Dialogo generico: devuelve una promesa con los valores o null si se cancela */
  function pedir(cfg) {
    return new Promise(function (resolve) {
      var d = $('#dlg'), f = $('#dlg-f'), box = $('#dlg-campos'), err = $('#dlg-err');
      $('#dlg-t').textContent = cfg.titulo; $('#dlg-p').textContent = cfg.texto || ''; limpia(box); err.textContent = '';
      (cfg.campos || []).forEach(function (c) {
        var l = el('label', null, c.label); l.setAttribute('for', 'dc-' + c.id); box.appendChild(l);
        var i = c.opciones ? el('select') : c.largo ? el('textarea') : el('input');
        i.id = 'dc-' + c.id; if (c.tipo) i.type = c.tipo; if (c.valor != null) i.value = c.valor; if (c.ph) i.placeholder = c.ph; if (c.min != null) i.min = c.min; if (c.max != null) i.max = c.max; if (c.step) i.step = c.step;
        if (c.opciones) c.opciones.forEach(function (o) { var op = el('option', null, o[1]); op.value = o[0]; i.appendChild(op); });
        box.appendChild(i);
      });
      var ok = $('#dlg-ok'); ok.textContent = cfg.ok || 'Confirmar'; ok.className = 'btn ' + (cfg.peligro ? 'peligro' : 'main');
      function leer() { var v = {}; (cfg.campos || []).forEach(function (c) { v[c.id] = $('#dc-' + c.id).value.trim(); }); return v; }
      function fin(v) { f.removeEventListener('submit', enviar); $('#dlg-no').removeEventListener('click', no); d.removeEventListener('cancel', no); if (d.open) d.close(); resolve(v); }
      function enviar(e) { e.preventDefault(); var v = leer(), m = cfg.validar ? cfg.validar(v) : ''; if (m) { err.textContent = m; return; } fin(v); }
      function no(e) { if (e && e.preventDefault) e.preventDefault(); fin(null); }
      f.addEventListener('submit', enviar); $('#dlg-no').addEventListener('click', no); d.addEventListener('cancel', no);
      d.showModal(); var p = $('input,select,textarea', box); if (p) p.focus(); else ok.focus();
    });
  }

  /* Auditoria: registro de solo escritura */
  function auditar(accion, detalle) {
    var tb = $('#tabla-audit'), tr = el('tr', 'nuevo'); tr.appendChild(el('td', null, 'ahora')); tr.appendChild(el('td', null, 'Administración'));
    var td = el('td'); td.appendChild(el('code', null, accion)); tr.appendChild(td); tr.appendChild(el('td', null, detalle));
    var cuerpo = tb.tBodies[0] || tb, primera = tb.rows[1]; cuerpo.insertBefore(tr, primera && primera.parentNode === cuerpo ? primera : null);
    var rec = $('#reciente'); if (rec) { var li = el('li'); li.appendChild(el('span', 'k', accion)); li.appendChild(document.createTextNode(detalle)); rec.insertBefore(li, rec.firstChild); while (rec.children.length > 5) rec.removeChild(rec.lastChild); }
  }
  (function () { var rec = $('#reciente'); if (!rec) return; $$('#tabla-audit tr').slice(1, 4).forEach(function (r) { var li = el('li'); li.appendChild(el('span', 'k', r.cells[2].textContent)); li.appendChild(document.createTextNode(r.cells[3].textContent)); rec.appendChild(li); }); })();

  function estado(td, texto, cls) { limpia(td); td.appendChild(el('span', 'estado ' + (cls || ''), texto)); }
  function contar() {
    var c = $$('#tabla-cisco tr[data-estado="pendiente"]').length + $$('#tabla-cisco tr[data-estado="error"]').length;
    var e = $$('#tabla-examenes tr[data-estado="pendiente"]').length, p = $$('#tabla-don tr[data-estado="pendiente"]').length;
    [['#b-cisco', c], ['#k-cisco', c], ['#b-examenes', e], ['#k-examenes', e], ['#k-pagos', p]].forEach(function (x) { var n = $(x[0]); if (n) n.textContent = String(x[1]); });
    var b = $('#b-cisco'); if (b) b.hidden = c === 0; var be = $('#b-examenes'); if (be) be.hidden = e === 0;
  }
  contar();
  function fila(b) { return b.closest('tr'); }
  function nombre(tr) { var b = $('b', tr.cells[0]); return (b || tr.cells[0]).textContent; }
  function chipRol(t) { return el('span', 'rol', t); }

  var ACC = {
    'rol-instructor': function (b, tr) {
      var rol = $('.roles', tr), tiene = $$('.rol', rol).some(function (r) { return r.textContent === 'instructor'; });
      return pedir({ titulo: (tiene ? 'Quitar rol de instructor a ' : 'Hacer instructor a ') + nombre(tr), texto: tiene ? 'Dejará de poder crear cursos y grupos. Conservará su rol de estudiante.' : 'Podrá crear cursos y grupos. La acción queda en la auditoría.' }).then(function (v) {
        if (!v) return;
        if (tiene) { $$('.rol', rol).forEach(function (r) { if (r.textContent === 'instructor') rol.removeChild(r); }); b.textContent = 'Hacer instructor'; }
        else { rol.insertBefore(chipRol('instructor'), rol.firstChild); b.textContent = 'Quitar instructor'; }
        auditar(tiene ? 'role.revoke' : 'role.grant', nombre(tr) + ' → instructor'); toast('Rol actualizado');
      });
    },
    'suspender': function (b, tr) {
      if (tr.hasAttribute('data-self')) { toast('No puedes suspender tu propia cuenta'); return; }
      return pedir({ titulo: 'Suspender a ' + nombre(tr), texto: 'No podrá acceder a su actividad hasta que se reactive. Indica el motivo (queda en la auditoría).', campos: [{ id: 'motivo', label: 'Motivo', largo: true, ph: 'Ej. Uso indebido de la cuenta' }], ok: 'Suspender', peligro: true, validar: function (v) { return v.motivo.length < 3 ? 'Indica el motivo.' : ''; } }).then(function (v) {
        if (!v) return; tr.setAttribute('data-estado', 'suspendido'); estado(tr.cells[3], 'Suspendido', 'mal'); b.textContent = 'Reactivar'; b.setAttribute('data-act', 'reactivar'); auditar('user.suspended', nombre(tr) + ' · ' + v.motivo); toast('Cuenta suspendida');
      });
    },
    'reactivar': function (b, tr) {
      return pedir({ titulo: 'Reactivar a ' + nombre(tr), texto: 'Recuperará el acceso a su actividad.' }).then(function (v) { if (!v) return; tr.setAttribute('data-estado', 'activo'); estado(tr.cells[3], 'Activo', 'ok'); b.textContent = 'Suspender'; b.setAttribute('data-act', 'suspender'); auditar('user.active', nombre(tr)); toast('Cuenta reactivada'); });
    },
    'curso-estado': function (b, tr) {
      var pub = tr.getAttribute('data-estado') === 'publicado', t = $('.fila-c', tr).textContent;
      return pedir({ titulo: (pub ? 'Archivar «' : 'Publicar «') + t + '»', texto: pub ? 'Dejará de aparecer en el catálogo. Las personas ya matriculadas conservan su acceso.' : 'Aparecerá en el catálogo.' }).then(function (v) {
        if (!v) return; var n = pub ? 'archivado' : 'publicado'; tr.setAttribute('data-estado', n); estado(tr.cells[2], n[0].toUpperCase() + n.slice(1), n === 'publicado' ? 'ok' : ''); b.textContent = pub ? 'Publicar' : 'Archivar'; auditar('course.status', t + ' → ' + n); toast('Curso ' + n);
      });
    },
    'curso-nuevo': function () {
      return pedir({ titulo: 'Crear curso', texto: 'Se crea como borrador. La miniatura se genera con el icono y el color que elijas, igual que en el catálogo.', ok: 'Crear', campos: [
        { id: 't', label: 'Título', ph: 'Ej. Introducción a Linux' }, { id: 'm', label: 'Modalidad', opciones: [['open', 'Abierto (gratis)'], ['convenio', 'Por convenio'], ['cisco', 'Cisco Networking Academy']] },
        { id: 'n', label: 'Nota mínima para aprobar (0-100)', tipo: 'number', min: 0, max: 100, valor: 50 }, { id: 'g', label: 'Icono', opciones: [['network', 'Red'], ['shield', 'Seguridad'], ['spark', 'IA'], ['doc', 'Documento'], ['lock', 'Candado'], ['code', 'Código'], ['person', 'Persona']] },
        { id: 'c', label: 'Color', opciones: [['a', 'Violeta'], ['b', 'Lila'], ['c', 'Cian'], ['d', 'Claro']] }],
        validar: function (v) { if (v.t.length < 3 || v.t.length > 160) return 'El título debe tener entre 3 y 160 caracteres.'; var n = Number(v.n); if (!(n >= 0 && n <= 100)) return 'La nota mínima debe estar entre 0 y 100.'; return ''; } }).then(function (v) {
        if (!v) return; var tb = ($('#tabla-cursos').tBodies[0]), tr = el('tr'); tr.setAttribute('data-estado', 'borrador');
        var td = el('td'), fc = el('span', 'fila-c'), mc = el('span', 'mini-cover'), cv = el('div', 'cover k-' + v.c); cv.setAttribute('aria-hidden', 'true');
        var g = $('#g-' + v.g); if (g) cv.appendChild(g.content.cloneNode(true)); cv.appendChild(el('span', 'rosette')); mc.appendChild(cv); fc.appendChild(mc); fc.appendChild(el('span', null, v.t)); td.appendChild(fc); tr.appendChild(td);
        tr.appendChild(el('td', null, { open: 'Abierto', convenio: 'Convenio', cisco: 'Cisco' }[v.m])); var te = el('td'); te.appendChild(el('span', 'estado', 'Borrador')); tr.appendChild(te);
        tr.appendChild(el('td', null, v.n)); tr.appendChild(el('td', null, v.m === 'open' ? 'porcentaje' : 'unidades'));
        var ta = el('td', 'acc'), bb = el('button', 'btn sm', 'Publicar'); bb.type = 'button'; bb.setAttribute('data-act', 'curso-estado'); ta.appendChild(bb); tr.appendChild(ta); tb.appendChild(tr);
        auditar('course.create', v.t + ' (' + v.m + ')'); toast('Curso creado como borrador');
      });
    },
    'grupo-fee': function (b, tr) {
      if (tr.getAttribute('data-modalidad') === 'cisco') { toast('En los cursos Cisco no hay aportación por estudiante'); return; }
      return pedir({ titulo: 'Aportación de ' + nombre(tr), texto: 'Dato interno. Donativo acordado con la entidad, por estudiante, para fines asociativos. No lo paga el estudiante ni se muestra públicamente.', ok: 'Guardar', campos: [{ id: 'e', label: 'Euros por estudiante (0 si no hay aportación)', tipo: 'number', step: '0.5', min: 0, max: 5, valor: parseFloat($('.fee', tr).textContent.replace(',', '.')) || 0 }],
        validar: function (v) { var n = Number(v.e); return (n === 0 || (n >= 1 && n <= 5)) ? '' : 'La aportación debe ser 0 o estar entre 1 € y 5 € por estudiante.'; } }).then(function (v) {
        if (!v) return; $('.fee', tr).textContent = Number(v.e) === 0 ? '0,00 € por estudiante' : Number(v.e).toFixed(2).replace('.', ',') + ' € por estudiante'; auditar('group.update', nombre(tr) + ' · aportación ' + v.e + ' €'); toast('Aportación actualizada');
      });
    },
    'grupo-codigo': function (b, tr) {
      return pedir({ titulo: 'Generar un código nuevo para ' + nombre(tr), texto: 'El código anterior dejará de funcionar. Quienes ya estén dentro no se ven afectados.', ok: 'Generar' }).then(function (v) {
        if (!v) return; var A = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789', s = '', i; var u = new Uint32Array(8); crypto.getRandomValues(u);
        for (i = 0; i < 3; i++) s += A[u[i] % A.length]; s += '-'; for (i = 3; i < 8; i++) s += A[u[i] % A.length];
        var td = $('.codigo', tr); limpia(td); td.appendChild(el('b', null, s)); auditar('group.code', nombre(tr) + ' → ' + s); toast('Código nuevo: ' + s);
      });
    },
    'grupo-nuevo': function () {
      return pedir({ titulo: 'Nuevo convenio', texto: 'Se crea un grupo con su código de inscripción.', ok: 'Crear convenio', campos: [
        { id: 'c', label: 'Entidad', ph: 'Ej. Escola Mar' }, { id: 'n', label: 'Plazas', tipo: 'number', min: 1, max: 500, valor: 20 },
        { id: 'e', label: 'Aportación acordada (€ por estudiante, 0 si no hay)', tipo: 'number', step: '0.5', min: 0, max: 5, valor: 0 }],
        validar: function (v) { if (v.c.length < 2) return 'Indica la entidad.'; var e = Number(v.e); if (!(e === 0 || (e >= 1 && e <= 5))) return 'La aportación debe ser 0 o estar entre 1 € y 5 € por estudiante.'; return Number(v.n) >= 1 ? '' : 'Indica las plazas.'; } }).then(function (v) {
        if (!v) return; var tb = ($('#tabla-grupos').tBodies[0]), tr = el('tr'); tr.setAttribute('data-modalidad', 'convenio');
        var t0 = el('td'); t0.appendChild(el('b', null, v.c)); tr.appendChild(t0); tr.appendChild(el('td', null, 'Por asignar')); tr.appendChild(el('td', null, '0 de ' + v.n)); var tf = el('td', 'fee', Number(v.e).toFixed(2).replace('.', ',') + ' € por estudiante'); tr.appendChild(tf);
        var tc = el('td', 'codigo'); tc.appendChild(el('b', null, 'NUEVO-' + String(Math.floor(Math.random() * 90000) + 10000))); tr.appendChild(tc); tr.appendChild(el('td', null, '—'));
        var ta = el('td', 'acc'); [['Cambiar aportación', 'grupo-fee'], ['Nuevo código', 'grupo-codigo']].forEach(function (a) { var bb = el('button', 'btn sm', a[0]); bb.type = 'button'; bb.setAttribute('data-act', a[1]); ta.appendChild(bb); }); tr.appendChild(ta); tb.appendChild(tr);
        auditar('group.create', v.c); toast('Convenio creado');
      });
    },
    'mat-cancelar': function (b, tr) {
      return pedir({ titulo: 'Cancelar la matrícula de ' + tr.cells[0].textContent, texto: 'La persona recibirá un aviso con el motivo.', ok: 'Cancelar matrícula', peligro: true, campos: [{ id: 'motivo', label: 'Motivo', largo: true }], validar: function (v) { return v.motivo.length < 3 ? 'Indica el motivo.' : ''; } }).then(function (v) {
        if (!v) return; estado($('.est-m', tr), 'Cancelada', 'mal'); b.remove(); auditar('enrollment.cancel', tr.cells[0].textContent + ' · ' + v.motivo); toast('Matrícula cancelada y persona avisada');
      });
    },
    'don-recibida': function (b, tr) {
      return pedir({ titulo: 'Aportación de ' + nombre(tr), texto: 'Márcala como recibida cuando la entidad la haya realizado.', ok: 'Marcar recibida' }).then(function (v) {
        if (!v) return; tr.setAttribute('data-estado', 'recibida'); estado($('.est-d', tr), 'Recibida', 'ok'); b.remove(); contar(); auditar('donation.paid', nombre(tr)); toast('Aportación registrada');
      });
    },
    'cisco-alta': function (b, tr) {
      return pedir({ titulo: 'Dar de alta a ' + tr.cells[0].textContent, texto: 'Regístrala tras darla de alta en Cisco Networking Academy. La persona recibirá estos datos en sus notificaciones.', ok: 'Registrar alta', campos: [{ id: 'u', label: 'Usuario en Cisco', ph: 'correo@ejemplo.org' }, { id: 'k', label: 'Clase', ph: 'Ej. Fundamentos de redes · IES Can Rull' }], validar: function (v) { return v.u.length < 3 || v.k.length < 3 ? 'Faltan el usuario y la clase de Cisco.' : ''; } }).then(function (v) {
        if (!v) return; tr.setAttribute('data-estado', 'hecha'); estado($('.est-q', tr), 'Alta hecha', 'ok'); limpia($('.acc', tr)); contar(); auditar('cisco.active', tr.cells[0].textContent + ' · ' + v.k); toast('Alta registrada: se avisa a la persona con su usuario y su clase');
      });
    },
    'cisco-error': function (b, tr) {
      return pedir({ titulo: 'Error en el alta de ' + tr.cells[0].textContent, texto: 'La persona verá este motivo y lo que debe corregir.', ok: 'Registrar error', peligro: true, campos: [{ id: 'm', label: 'Motivo', largo: true, ph: 'Ej. El correo ya existe en Cisco. Indícanos otro.' }], validar: function (v) { return v.m.length < 5 ? 'Indica el motivo del error.' : ''; } }).then(function (v) {
        if (!v) return; tr.setAttribute('data-estado', 'error'); estado($('.est-q', tr), 'Error', 'mal'); var a = $('.acc', tr); limpia(a); var r = el('button', 'btn sm', 'Reintentar'); r.type = 'button'; r.setAttribute('data-act', 'cisco-reintentar'); a.appendChild(r); contar(); auditar('cisco.error', tr.cells[0].textContent + ' · ' + v.m); toast('Error registrado y persona avisada');
      });
    },
    'cisco-reintentar': function (b, tr) {
      tr.setAttribute('data-estado', 'pendiente'); estado($('.est-q', tr), 'Pendiente', ''); var a = $('.acc', tr); limpia(a);
      [['Dar de alta', 'cisco-alta', 'btn main sm'], ['Marcar error', 'cisco-error', 'btn sm']].forEach(function (x) { var bb = el('button', x[2], x[0]); bb.type = 'button'; bb.setAttribute('data-act', x[1]); a.appendChild(bb); });
      contar(); auditar('cisco.pending', tr.cells[0].textContent); toast('Vuelve a la cola');
    },
    'exam-valido': function (b, tr) { return revisa(b, tr, 'valido', 'Dar por válido el intento de '); },
    'exam-invalido': function (b, tr) { return revisa(b, tr, 'invalido', 'Invalidar el intento de '); },
    'cert-revocar': function (b, tr) {
      return pedir({ titulo: 'Revocar el certificado ' + tr.cells[0].textContent, texto: 'Dejará de verificarse como válido y la persona recibirá un aviso.', ok: 'Revocar', peligro: true, campos: [{ id: 'm', label: 'Motivo', largo: true }], validar: function (v) { return v.m.length < 3 ? 'Indica el motivo.' : ''; } }).then(function (v) {
        if (!v) return; estado($('.est-c', tr), 'Revocado', 'mal'); b.remove(); auditar('certificate.revoke', tr.cells[0].textContent + ' · ' + v.m); toast('Certificado revocado');
      });
    }
  };
  function revisa(b, tr, r, pre) {
    return pedir({ titulo: pre + tr.cells[0].textContent, texto: r === 'invalido' ? 'El intento dejará de contar para la media del curso. Se avisa a la persona.' : 'La nota se confirma y cuenta para la media del curso.', ok: r === 'invalido' ? 'Invalidar' : 'Dar por válido', peligro: r === 'invalido' }).then(function (v) {
      if (!v) return; tr.setAttribute('data-estado', r); estado($('.est-e', tr), r === 'valido' ? 'Válido' : 'Inválido', r === 'valido' ? 'ok' : 'mal'); limpia($('.acc', tr)); contar(); auditar('exam.review', tr.cells[0].textContent + ' → ' + r); toast('Revisión registrada');
    });
  }
  document.addEventListener('click', function (e) {
    var b = e.target.closest('[data-act]'); if (!b || !ACC[b.getAttribute('data-act')]) return;
    var tr = fila(b); var p = ACC[b.getAttribute('data-act')](b, tr); if (p && p.then) p.then(contar);
  });

  function filtro(inp, tabla) { var i = $(inp); if (!i) return; i.addEventListener('input', function () { var q = i.value.toLowerCase(); $$(tabla + ' tr').slice(1).forEach(function (r) { r.hidden = q && r.textContent.toLowerCase().indexOf(q) < 0; }); }); }
  filtro('#f-usuarios', '#tabla-usuarios'); filtro('#f-audit', '#tabla-audit');

  var fa = $('#form-aviso'); if (fa) fa.addEventListener('submit', function (e) {
    e.preventDefault(); var t = $('#av-t').value.trim(), m = $('#av-m').value.trim(), r = $('#av-res'), n = Number($('#av-aud').value);
    if (t.length < 3 || m.length < 3) { r.className = 'res falta'; r.textContent = 'Escribe un título y un mensaje (mínimo 3 caracteres cada uno).'; return; }
    if (n > 5000) { r.className = 'res falta'; r.textContent = 'Demasiados destinatarios (máximo 5.000).'; return; }
    pedir({ titulo: 'Enviar aviso a ' + n.toLocaleString('es-ES') + ' personas', texto: '«' + t + '»', ok: 'Enviar' }).then(function (v) { if (!v) return; r.className = 'res ok'; r.textContent = 'Aviso enviado a ' + n.toLocaleString('es-ES') + ' personas.'; auditar('notification.broadcast', t + ' · ' + n + ' destinatarios'); fa.reset(); });
  });
  var fj = $('#form-ajustes'); if (fj) fj.addEventListener('submit', function (e) {
    e.preventDefault(); var r = $('#aj-res'), d = Number($('#aj-dur').value), p = $('#aj-plazo').value.trim();
    if (!(d >= 1 && d <= 360)) { r.className = 'res falta'; r.textContent = 'La duración del examen debe estar entre 1 y 360 minutos.'; return; }
    if (p && !(Number(p) >= 1 && Number(p) <= 60)) { r.className = 'res falta'; r.textContent = 'El plazo debe estar entre 1 y 60 días laborables.'; return; }
    r.className = 'res ok'; r.textContent = 'Ajustes guardados.'; auditar('setting.set', 'registro=' + $('#aj-registro').checked + ', mantenimiento=' + $('#aj-mant').checked + ', examen=' + d + ' min' + (p ? ', plazo Cisco=' + p + ' días' : ''));
  });
})();
