// PlacetaID y cuenta para la PostBeca. El DIP y el IBAN nunca se escriben ni pasan completos por el navegador.
const ERRORES = { sin_placetaid: 'Vincula antes tu PlacetaID.', placetaid_caducado: 'Tu acceso de PlacetaID ha caducado: pulsa «Actualizar PlacetaID».', not_configured: 'Este servicio todavía no está configurado.',
  selector_no_disponible: 'Placeta One no ha podido abrir la elección de cuenta. Inténtalo más tarde.' };

export async function vistaCuenta(caja, { client, el, p, boton, aviso, repinta }) {
  const [e] = await client.rpc('my_placetaid');
  const ir = () => location.assign('/api/auth/placetaid?modo=vincular');
  caja.append(el('div', { class: 'panel' }, el('h2', { text: 'PlacetaID' }),
    p(e?.vinculado ? `Vinculado con el DIP ${e.dip_oculto}. Puedes entrar con Google o con PlacetaID.` : 'Vincula tu PlacetaID para poder recibir PostBecas y entrar también con él.'),
    boton(e?.vinculado ? 'Actualizar PlacetaID' : 'Vincular PlacetaID', ir, 'btn main sm')));
  if (!e?.vinculado) return;
  caja.append(el('div', { class: 'panel' }, el('h2', { text: 'Cuenta para mi PostBeca' }), p(e.cuenta ? `Cuenta elegida: ${e.cuenta}` : 'Todavía no has elegido cuenta.'),
    p('La PostBeca la asigna la administración según presupuesto: solo cuenta lo aprobado (módulos y examen final; hasta 300 Pz por curso, 200 Pz los de Cisco). Aprobar no garantiza el abono.', 'mut'),
    boton(e.cuenta ? 'Cambiar de cuenta' : 'Elegir cuenta', async () => {
      const ventana = window.open('about:blank', 'placeta-cuentas', 'width=440,height=700');   // dentro del clic, para que no se bloquee
      if (!ventana) { aviso('Permite las ventanas emergentes para elegir tu cuenta.', true); return; }
      try {
        const { url } = await client.api('cuenta', {});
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
    }, 'btn main sm')));
}
