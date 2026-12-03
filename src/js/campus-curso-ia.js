// Administracion · crear un curso con IA. La IA solo propone: el curso se revisa aqui y se guarda como BORRADOR.
import { pintaBloque } from './campus-bloques.js';

const ERRORES = {
  ia_no_configurada: 'Falta ANTHROPIC_API_KEY en el servidor. Mientras tanto puedes pegar el JSON de otra IA.',
  prompt_no_valido: 'Describe el curso con entre 10 y 4000 caracteres.', forbidden: 'Tu cuenta no puede crear cursos.', sin_sesion: 'La sesión ha caducado. Vuelve a entrar.',
  ia_invalida: 'La IA no devolvió un curso válido. Inténtalo de nuevo o simplifica la petición.', ia_truncada: 'El curso salió demasiado largo. Prueba con el tamaño «rápido» o menos módulos.',
  ia_no_disponible: 'La IA no está disponible ahora mismo. Inténtalo en unos minutos.', curso_no_valido: 'El curso no es válido.', not_configured: 'El servicio de cuentas no está configurado.'
};
const TIPO = { teoria: 'Teoría', video: 'Vídeo', imagenes: 'Imágenes', laboratorio: 'Laboratorio', cuestionario: 'Cuestionario' };

export async function vistaCursoIa(caja, { client, el, p, aviso }) {
  const info = await client.api('cursos-ia').catch(() => ({ ia: false, instrucciones: '' }));
  const salida = el('div'), estado = el('p', { class: 'res', role: 'status' });
  let actual = null, origen = {};
  const falla = (e) => { estado.className = 'res falta'; estado.textContent = e.detalle || (e.errores ? `${ERRORES[e.message] || 'Error'} ${e.errores.join('; ')}` : ERRORES[e.message] || 'No se pudo completar. Inténtalo de nuevo.'); };
  const llama = async (b, texto, cuerpo, alOk) => {
    b.disabled = true; b.setAttribute('aria-busy', 'true'); estado.className = 'res'; estado.textContent = texto;
    try { const r = await client.api('cursos-ia', cuerpo); estado.textContent = ''; await alOk(r); } catch (e) { falla(e); } finally { b.disabled = false; b.removeAttribute('aria-busy'); }
  };
  const boton = (t, cls, fn) => { const b = el('button', { type: 'button', class: cls, text: t }); b.addEventListener('click', () => fn(b)); return b; };

  const prompt = el('textarea', { id: 'ia-prompt', rows: 5, maxlength: 4000, placeholder: 'Ej.: Curso de introducción a la ciberseguridad personal para adolescentes: contraseñas, phishing, privacidad en redes y copias de seguridad. Con prácticas guiadas.' });
  const sel = (id, opciones) => el('select', { id }, ...opciones.map(([v, t]) => el('option', { value: v, text: t })));
  const nivel = sel('ia-nivel', [['inicial', 'Inicial'], ['intermedio', 'Intermedio'], ['avanzado', 'Avanzado']]), idioma = sel('ia-idioma', [['es', 'Español'], ['ca', 'Català'], ['en', 'English']]),
    tamano = sel('ia-tamano', [['completo', 'Completo (4 módulos, tarda 1-2 min)'], ['rapido', 'Rápido (2 módulos, unos segundos)']]);
  const marca = (id, t, on = true) => { const i = el('input', { type: 'checkbox', id, checked: on || null }); return [i, el('label', { class: 'op', for: id }, i, el('span', { text: t }))]; };
  const [lab, labL] = marca('ia-lab', 'Laboratorios prácticos'), [mm, mmL] = marca('ia-mm', 'Vídeos (guion y transcripción) y diagramas'), [ex, exL] = marca('ia-ex', 'Examen final');
  const nuevoCurso = (curso, o) => { actual = curso; origen = o; pintaCurso(); };

  caja.append(el('h2', { text: 'Crear un curso con IA' }),
    p('Describe el curso y la IA redacta módulos, teoría, laboratorios, vídeos (guion y transcripción), diagramas, cuestionarios y examen. Se guarda como borrador: tú lo revisas y lo publicas.'),
    info.ia ? null : el('p', { class: 'aviso', text: 'La IA no está configurada en el servidor (falta ANTHROPIC_API_KEY). Puedes usar «Ya tengo el curso» con cualquier otra IA.' }),
    el('div', { class: 'panel' }, el('label', { for: 'ia-prompt', text: 'Qué curso quieres' }), prompt,
      el('div', { class: 'ia-opciones' }, el('div', {}, el('label', { for: 'ia-nivel', text: 'Nivel' }), nivel), el('div', {}, el('label', { for: 'ia-idioma', text: 'Idioma' }), idioma), el('div', {}, el('label', { for: 'ia-tamano', text: 'Tamaño' }), tamano)),
      labL, mmL, exL,
      el('p', {}, boton('Generar curso', 'btn main sm', (b) => llama(b, 'La IA está redactando el curso… puede tardar hasta un par de minutos.', {
        accion: 'generar', prompt: prompt.value, opciones: { nivel: nivel.value, idioma: idioma.value, tamano: tamano.value, laboratorios: lab.checked, multimedia: mm.checked, examen: ex.checked }
      }, (r) => nuevoCurso(r.curso, { tipo: 'ia', modelo: r.modelo, prompt_sha256: r.prompt_sha256 }))))),
    el('details', { class: 'panel' }, el('summary', { text: 'Ya tengo el curso (JSON de otra IA)' }),
      p('Copia las instrucciones, pégalas en la IA que prefieras junto con tu petición, y pega aquí el JSON que devuelva.', 'mut'),
      el('p', {}, boton('Copiar instrucciones', 'btn sm', async (b) => { try { await navigator.clipboard.writeText(info.instrucciones); b.textContent = 'Copiadas'; } catch { aviso('No se pudo copiar.', true); } })),
      el('label', { for: 'ia-json', text: 'JSON del curso' }), el('textarea', { id: 'ia-json', rows: 6, maxlength: 400000 }),
      el('p', {}, boton('Revisar JSON', 'btn sm', (b) => {
        let curso; try { const t = document.getElementById('ia-json').value; curso = JSON.parse(t.slice(t.indexOf('{'), t.lastIndexOf('}') + 1)); } catch { estado.className = 'res falta'; estado.textContent = 'Eso no es un JSON válido.'; return; }
        return llama(b, 'Comprobando el curso…', { accion: 'validar', curso }, (r) => nuevoCurso(r.curso, { tipo: 'pegado' }));
      }))), estado, salida);

  function pintaCurso() {
    const c = actual, unidades = c.modulos.reduce((n, m) => n + m.unidades.length, 0);
    const detalle = (u) => {
      const d = el('details', { class: 'ia-unidad' }, el('summary', {}, el('span', { class: 'tag', text: TIPO[u.tipo] }), ` ${u.titulo}`));
      if (u.tipo === 'cuestionario') u.preguntas.forEach((q, i) => d.append(el('p', {}, el('b', { text: `${i + 1}. ${q.p}` })), el('ul', {}, ...q.o.map((o, k) => el('li', { text: `${k === q.ok ? '✓ ' : ''}${o}` }))), p(q.e, 'mut')));
      else u.bloques.forEach((b) => d.append(pintaBloque(b)));
      return d;
    };
    salida.replaceChildren(el('article', { class: 'panel' }, el('h3', { text: 'Revisa el borrador' }), el('h2', { text: c.titulo }), p(c.resumen), p(`${c.horas} h · ${c.nivel} · ${c.modulos.length} módulos · ${unidades} unidades${c.examen ? ` · examen de ${c.examen.preguntas.length} preguntas` : ''}`, 'mut'),
      el('h4', { text: 'Objetivos' }), el('ul', {}, ...c.objetivos.map((o) => el('li', { text: o }))),
      ...c.modulos.flatMap((m) => [el('h4', { text: m.titulo }), ...m.unidades.map(detalle)]),
      c.examen ? el('details', { class: 'ia-unidad' }, el('summary', {}, el('span', { class: 'tag', text: 'Examen' }), ` ${c.examen.minutos} min · ${c.examen.por_intento} preguntas por intento · ${c.examen.intentos} intento(s)`),
        ...c.examen.preguntas.map((q, i) => el('p', { text: `${i + 1}. ${q.p}` }))) : null,
      p('Contenido generado: léelo antes de publicarlo. Los vídeos son guiones, hay que grabarlos.', 'aviso'),
      el('p', { class: 'fila-q' }, boton('Guardar como borrador', 'btn main sm', (b) => llama(b, 'Guardando…', { accion: 'guardar', curso: c, origen }, () => {
        salida.replaceChildren(el('div', { class: 'panel' }, el('h3', { text: 'Borrador creado' }), p(`«${c.titulo}» está en Cursos como borrador a tu nombre. Revísalo y publícalo desde la sección Cursos.`)));
        actual = null;
      })), boton('Descartar', 'btn sm', () => { actual = null; salida.replaceChildren(); estado.textContent = ''; }))));
    salida.scrollIntoView({ block: 'start' });
  }
}
