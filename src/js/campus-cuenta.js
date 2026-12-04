// PlacetaID y cuenta para la PostBeca. El DIP y el IBAN nunca se escriben ni pasan completos por el navegador.
const ERRORES = { sin_placetaid: 'Vincula antes tu PlacetaID.', placetaid_caducado: 'Tu acceso de PlacetaID ha caducado: pulsa «Actualizar PlacetaID».', not_configured: 'Este servicio todavía no está configurado.',
  cuenta_no_valida: 'No se ha guardado la cuenta. Para Placeta Joven tiene que ser tu cuenta Joven.',
  selector_incompatible: 'PlacetaID no ha enviado el comprobante que pide la elección de cuenta. Pulsa «Actualizar PlacetaID» y vuelve a probar.',
  selector_no_disponible: 'Placeta One no ha podido abrir la elección de cuenta. Inténtalo más tarde.' };

export async function vistaCuenta(caja, { client, el, p, boton, aviso, repinta, invitaPlacetas }) {
  const [[e], vales] = await Promise.all([client.rpc('my_placetaid'), client.rpc('my_vouchers').catch(() => [])]);
  await client.api('postbecas', { accion: 'sincronizar' }).catch(() => {});   // pone al dia reservas y pagos
  const becas = await client.rpc('my_postbecas').catch(() => []);
  const E = { pendiente: 'Por reclamar', reclamado: 'Reclamado', caducado: 'Caducado' };
  if (e?.vinculado && becas.length) caja.append(el('div', { class: 'panel' }, el('h2', { text: 'Mis PostBecas' }),
    p('Tu plaza en la PostBeca se apunta al matricularte. Cada módulo que apruebas se envía en ese momento a tu cuenta de Placeta One.', 'mut'),
    el('ul', {}, ...becas.map((b) => el('li', {}, el('b', { text: b.curso }),
      el('span', { text: ` · máximo ${b.maximo} Pz · aprobado ${b.aprobado} Pz · recibido ${b.recibido} Pz${Number(b.preparado) > 0 ? ` · ${b.preparado} Pz el ${new Date(b.fecha).toLocaleDateString('es-ES')}` : ''}${b.completo ? ' · curso acabado' : ''}` }))))));
  if (vales.length) caja.append(el('div', { class: 'panel' }, el('h2', { text: 'Mis vouchers de PostBeca' }),
    p('Tienes 30 días desde que aprobaste: 1) vincula tu PlacetaID aquí abajo; 2) elige tu cuenta (la cuenta Joven si el curso es de Placeta Joven); 3) la beca se reserva y se paga automáticamente. Si caduca sin vincular, la beca de ese curso se pierde.'),
    el('ul', {}, ...vales.map((v) => el('li', {}, el('b', { text: v.codigo }), el('span', { text: ` · ${v.curso} · ${E[v.estado]}${v.estado === 'pendiente' ? ` hasta el ${new Date(v.caduca).toLocaleDateString('es-ES')}` : ''}` }))))));
  const ir = () => { location.assign('/api/auth/placetaid?modo=vincular'); return new Promise(() => {}); };   // el boton sigue en espera hasta salir
  caja.append(el('div', { class: 'panel' }, el('h2', { text: 'PlacetaID' }),
    p(e?.vinculado ? `Vinculado con el DIP ${e.dip_oculto}. Puedes entrar con Google o con PlacetaID.` : 'PlacetaID es la identidad digital de Grupo de La Placeta. Vincúlala a esta cuenta para entrar también con ella.'),
    boton(e?.vinculado ? 'Actualizar PlacetaID' : 'Vincular PlacetaID', ir, 'btn main sm')));
  if (!e?.vinculado) { if (invitaPlacetas) caja.append(invitaPlacetas('Si vinculas tu PlacetaID, verás qué cursos dan Placetas (PostBeca) y podrás elegir la cuenta donde recibirlas.')); return; }
  const joven = await client.rpc('my_cuenta_joven').catch(() => undefined);   // sin la actualizacion de la base no se ofrece
  const elegir = (tipo) => async () => {
    const ventana = window.open('about:blank', 'placeta-cuentas', 'width=440,height=700');   // dentro del clic, para que no se bloquee
    if (!ventana) { aviso('Permite las ventanas emergentes para elegir tu cuenta.', true); return; }
    try {
      const { url } = await client.api('cuenta', tipo ? { tipo } : {});
      ventana.opener = null; ventana.location.href = url;
      aviso('Elige la cuenta en la ventana que se ha abierto…');
      for (let i = 0; i < 100; i += 1) {   // la solicitud caduca a los 5 minutos
        await new Promise((r) => setTimeout(r, 3000));
        const { estado } = await client.api('cuenta');
        if (estado === 'autorizada') { await repinta(); aviso('Cuenta guardada.'); return; }
        if (estado !== 'pendiente') break;
      }
      aviso('No se ha elegido ninguna cuenta.', true);
    } catch (err) { ventana.close(); aviso(ERRORES[err.message] || 'No se pudo elegir la cuenta.', true); }
  };
  const panelCuenta = (titulo, cuenta, texto, tipo) => el('div', { class: 'panel' }, el('h2', { text: titulo }),
    p(cuenta ? `Cuenta elegida: ${cuenta}` : 'Todavía no has elegido cuenta.'), p(texto, 'mut'),
    boton(cuenta ? 'Cambiar de cuenta' : 'Elegir cuenta', elegir(tipo), 'btn main sm'));
  caja.append(panelCuenta('Cuenta para mi PostBeca', e.cuenta,
    'La PostBeca depende del presupuesto: solo cuenta lo aprobado (módulos y examen final; hasta 300 Pz por curso, y 200 Pz más si incluye Cisco: máximo 500 Pz). Aprobar no garantiza el abono.'));
  if (joven !== undefined) caja.append(panelCuenta('Cuenta Placeta Joven', joven,
    'Obligatoria para cobrar la PostBeca de los cursos de Placeta Joven: ese dinero solo se puede usar desde tu cuenta Joven. Si no la eliges, no se envía.', 'joven'));
}
