import config from './config.js';
import { createClient } from './supabase-lite.js';
import { verifica, normaliza, MENSAJES } from './verificar-core.js';

const $ = (s) => document.querySelector(s);
const campo = $('#codigo'), estado = $('#verif-estado'), datos = $('#verif-datos'), boton = $('#verif button');
const demo = !config.supabaseUrl || !config.anonKey;
let buscar;
if (demo) {
  $('#verif-demo').hidden = false;
  buscar = async (codigo) => {
    const r = await fetch(new URL('../data/muestras.json', import.meta.url));
    if (!r.ok) throw new Error('Sin datos de muestra');
    return (await r.json()).filter((c) => c.codigo === codigo).map((c) => ({ valid: true, holder_name: c.nombre, course_title: c.curso, issued_at: c.fecha }));
  };
} else {
  const client = createClient({ url: config.supabaseUrl, anonKey: config.anonKey, schema: config.schema });
  buscar = (codigo) => client.rpc('verify_certificate', { code: codigo });
}

async function comprueba() {
  boton.disabled = true; datos.hidden = true; estado.className = 'res'; estado.textContent = 'Comprobando…';
  const r = await verifica(campo.value, buscar);
  estado.className = 'res ' + (r.estado === 'valido' ? 'ok' : 'falta');
  estado.textContent = MENSAJES[r.estado] + (demo && r.estado === 'valido' ? ' (Muestra ficticia, sin valor.)' : '');
  if (r.titular) {
    $('#v-titular').textContent = r.titular; $('#v-curso').textContent = r.curso;
    $('#v-fecha').textContent = new Date(r.fecha + 'T00:00:00').toLocaleDateString('es-ES', { day: 'numeric', month: 'long', year: 'numeric' });
    datos.hidden = false;
  }
  boton.disabled = false;
}
$('#verif').addEventListener('submit', (e) => { e.preventDefault(); campo.value = normaliza(campo.value); comprueba(); });
const inicial = new URLSearchParams(location.search).get('codigo');
if (inicial) { campo.value = normaliza(inicial).slice(0, 40); comprueba(); }
