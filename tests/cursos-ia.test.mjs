import { test } from 'node:test';
import assert from 'node:assert/strict';
import { validaCurso, aGuardar, slugDe } from '../api/_lib/cursos/esquema.mjs';
import { handle, extraeJson } from '../api/cursos-ia.mjs';
import { INSTRUCCIONES } from '../api/_lib/cursos/prompt.mjs';

const preg = (i) => ({ p: `Pregunta número ${i} del curso`, o: ['Opción uno', 'Opción dos', 'Opción tres'], ok: i % 3, e: 'Porque sí, explicación breve.' });
const quiz = (t) => ({ tipo: 'cuestionario', titulo: t, preguntas: [preg(1), preg(2), preg(3)] });
export const CURSO = () => ({
  titulo: 'Ciberseguridad personal', resumen: 'Aprende a protegerte en internet con prácticas guiadas.', descripcion: 'Curso básico.', nivel: 'inicial', horas: 6,
  objetivos: ['Crear contraseñas seguras', 'Detectar correos de phishing', 'Hacer copias de seguridad'],
  modulos: [
    { titulo: 'Contraseñas', unidades: [
      { tipo: 'teoria', titulo: 'Qué hace segura una contraseña', bloques: [{ h: 'Idea' }, { p: 'Una contraseña larga es mejor que una compleja.' }, { ul: ['Larga', 'Única'] }, { ol: ['Uno', 'Dos'] }, { aviso: 'Nunca la compartas.' }, { codigo: { lenguaje: 'texto', texto: 'correcto caballo bateria' } }, { tabla: { cabecera: ['Tipo', 'Ejemplo'], filas: [['Frase', 'a b c'], ['Corta', 'x1']] } }] },
      { tipo: 'video', titulo: 'Gestores de contraseñas', bloques: [{ video: { titulo: 'Gestores', duracion_min: 4, guion: 'Escena 1: presentamos el gestor de contraseñas.', transcripcion: 'Hoy vamos a ver cómo funciona un gestor de contraseñas.' } }] },
      { tipo: 'imagenes', titulo: 'Cómo viaja un acceso', bloques: [{ diagrama: { tipo: 'estrella', titulo: 'Acceso', alt: 'Diagrama con el servidor en el centro y los dispositivos alrededor', nodos: ['Servidor', 'Móvil', 'Portátil', 'Tablet'] } }] },
      { tipo: 'laboratorio', titulo: 'Practica con un gestor', bloques: [{ laboratorio: { objetivo: 'Instalar un gestor y guardar tres cuentas.', materiales: ['Ordenador'], pasos: ['Instala el gestor', 'Crea una cuenta maestra', 'Guarda una contraseña'], entrega: 'Una captura sin datos personales.', criterios: ['Cuenta maestra larga', 'Sin datos visibles'] } }] },
      quiz('Comprueba'),
    ] },
    { titulo: 'Phishing', unidades: [{ tipo: 'teoria', titulo: 'Señales de alerta', bloques: [{ p: 'Desconfía de la urgencia.' }] }, quiz('Comprueba 2')] }
  ],
  examen: { minutos: 20, por_intento: 8, intentos: 1, preguntas: Array.from({ length: 10 }, (_, i) => preg(i + 1)) }
});

test('un curso completo valido se acepta y se limpia', () => {
  const v = validaCurso(CURSO()); assert.equal(v.ok, true, v.errores.join('|'));
  assert.equal(v.curso.modulos[0].unidades[4].preguntas.length, 3);
});
test('rechaza tipos, bloques y formas no admitidas (incluido HTML inyectado como bloque)', () => {
  const m = (f) => { const c = CURSO(); f(c); return validaCurso(c); };
  for (const f of [(c) => { c.modulos[0].unidades[0].tipo = 'script'; }, (c) => { c.modulos[0].unidades[0].bloques = [{ html: '<script>alert(1)</script>' }]; },
    (c) => { c.modulos[0].unidades[0].bloques = [{ p: 'a', h: 'b' }]; }, (c) => { c.modulos[0].unidades[1].bloques = [{ p: 'sin vídeo' }]; }, (c) => { c.modulos[0].unidades[0].bloques = [{ laboratorio: {} }]; },
    (c) => { c.modulos[0].unidades[4].preguntas[0].ok = 7; }, (c) => { c.modulos[0].unidades[4].preguntas[0].o = ['igual', 'Igual']; }, (c) => { c.modulos = []; },
    (c) => { c.examen.por_intento = 50; }, (c) => { c.objetivos = ['uno']; }, (c) => { c.horas = 'muchas'; }, (c) => { c.titulo = 'x'.repeat(300); },
    (c) => { c.modulos[0].unidades[2].bloques[0].diagrama.tipo = 'raro'; }]) assert.equal(m(f).ok, false);
  assert.equal(validaCurso(null).ok, false); assert.equal(validaCurso([]).ok, false);
});
test('al guardar los pesos suman 100, el borrador lo dice y el slug es valido', () => {
  const g = aGuardar(validaCurso(CURSO()).curso, 'ab12cd', { tipo: 'ia' });
  const suma = g.modulos.flatMap((m) => m.unidades).reduce((n, u) => n + u.peso, 0) + g.examen.peso;
  assert.ok(Math.abs(suma - 100) < 0.011, String(suma)); assert.match(g.slug, /^[a-z0-9-]{3,80}$/);
  assert.match(g.descripcion, /Borrador generado con IA/); assert.equal(g.temario[0].units[0].kind, 'Teoría');
  assert.deepEqual(g.modulos[0].unidades.map((u) => u.kind), ['theory', 'video', 'image', 'lab', 'quiz']);
  const sin = CURSO(); delete sin.examen; const g2 = aGuardar(validaCurso(sin).curso, 'x'); assert.equal(g2.examen, undefined);
  assert.ok(Math.abs(g2.modulos.flatMap((m) => m.unidades).reduce((n, u) => n + u.peso, 0) - 100) < 0.011);
  assert.equal(slugDe('¡Qué curso! Ñandú', 'ff'), 'que-curso-nandu-ff');
});
test('extraeJson tolera texto alrededor y devuelve nulo si no hay objeto', () => {
  assert.deepEqual(extraeJson('Aquí va: {"a":1} fin'), { a: 1 }); assert.equal(extraeJson('nada'), null); assert.equal(extraeJson('{roto'), null);
});
test('las instrucciones para la IA describen todos los bloques admitidos', () => {
  for (const k of ['"h"', '"p"', '"aviso"', '"ul"', '"ol"', '"codigo"', '"tabla"', '"video"', '"diagrama"', '"laboratorio"', 'cuestionario']) assert.ok(INSTRUCCIONES.includes(k), k);
});

/* ---------- Endpoint ---------- */
const SITIO = 'https://edu.example.org';
const ENV = { PUBLIC_SITE_URL: SITIO, GOOGLE_CLIENT_ID: 'g', GOOGLE_CLIENT_SECRET: 'gs', PUBLIC_SUPABASE_URL: 'https://x.supabase.co', SUPABASE_SERVICE_ROLE_KEY: 'sb_secret_x', SUPABASE_JWT_SECRET: 's'.repeat(40), MFA_SECRET_KEY: 'm'.repeat(40), ANTHROPIC_API_KEY: 'k' };
const COOKIE = `__Host-pe_sesion=${'s'.repeat(43)}`;
const peticion = (m, cuerpo, h = {}) => new Request(`${SITIO}/api/cursos-ia`, { method: m, headers: { cookie: COOKIE, origin: SITIO, 'content-type': 'application/json', ...h }, body: cuerpo ? JSON.stringify(cuerpo) : undefined });
function entorno({ actor = 'uid-1', ia = [JSON.stringify(CURSO())] } = {}) {
  const llamadas = []; let n = 0;
  const fetchImpl = async (url, init) => {
    const u = String(url);
    if (u.includes('/rpc/')) {
      const nombre = u.split('/rpc/')[1], args = JSON.parse(init.body); llamadas.push([nombre, args]);
      const r = nombre === 'curso_ia_actor' ? actor : nombre === 'curso_ia_cuota' ? 9 : nombre === 'curso_ia_guarda' ? '11111111-1111-4111-8111-111111111111' : null;
      return new Response(JSON.stringify(r), { status: 200 });
    }
    if (u.startsWith('https://api.anthropic.com/')) { llamadas.push(['ia', JSON.parse(init.body)]); assert.equal(init.headers['x-api-key'], 'k'); return new Response(JSON.stringify({ stop_reason: 'end_turn', content: [{ type: 'text', text: ia[Math.min(n++, ia.length - 1)] }] }), { status: 200 }); }
    throw new Error('llamada inesperada ' + u);
  };
  return { fetchImpl, llamadas };
}
test('endpoint: exige sesion, origen propio y rol (administracion con MFA o instructor)', async () => {
  const { fetchImpl } = entorno();
  assert.equal((await handle(new Request(`${SITIO}/api/cursos-ia`), ENV, fetchImpl)).status, 401);
  assert.equal((await handle(peticion('POST', { accion: 'generar' }, { origin: 'https://otro.example' }), ENV, fetchImpl)).status, 403);
  assert.equal((await handle(peticion('POST', { accion: 'generar', prompt: 'Un curso de prueba largo' }), ENV, entorno({ actor: null }).fetchImpl)).status, 403);
  assert.equal((await handle(new Request(`${SITIO}/api/cursos-ia`, { method: 'PUT', headers: { cookie: COOKIE } }), ENV, fetchImpl)).status, 405);
  assert.equal((await handle(peticion('GET'), { ...ENV, MFA_SECRET_KEY: '' }, fetchImpl)).status, 503);
});
test('endpoint: generar valida la salida de la IA, gasta cuota y no guarda nada', async () => {
  const { fetchImpl, llamadas } = entorno(), r = await handle(peticion('POST', { accion: 'generar', prompt: 'Curso de ciberseguridad para adolescentes', opciones: { tamano: 'rapido' } }), ENV, fetchImpl), j = await r.json();
  assert.equal(r.status, 200); assert.equal(j.curso.titulo, 'Ciberseguridad personal'); assert.match(j.prompt_sha256, /^[0-9a-f]{64}$/);
  const ia = llamadas.find((x) => x[0] === 'ia')[1]; assert.equal(ia.model, 'claude-haiku-5-5'); assert.match(ia.messages[0].content, /Curso de ciberseguridad/);
  assert.deepEqual(llamadas.map((x) => x[0]).filter((x) => x !== 'ia'), ['curso_ia_actor', 'curso_ia_cuota']);
});
test('endpoint: si la IA se equivoca se le pide una correccion; si insiste, error sin guardar', async () => {
  const mal = JSON.stringify({ titulo: 'x' });
  const ok = entorno({ ia: [mal, JSON.stringify(CURSO())] }), r = await handle(peticion('POST', { accion: 'generar', prompt: 'Curso de ciberseguridad para todos' }), ENV, ok.fetchImpl);
  assert.equal(r.status, 200); assert.equal(ok.llamadas.filter((x) => x[0] === 'ia').length, 2);
  const peor = entorno({ ia: [mal] }), r2 = await handle(peticion('POST', { accion: 'generar', prompt: 'Curso de ciberseguridad para todos' }), ENV, peor.fetchImpl);
  assert.equal(r2.status, 502); assert.equal((await r2.json()).error, 'ia_invalida');
  assert.ok(!peor.llamadas.some((x) => x[0] === 'curso_ia_guarda'));
  const sinClave = await handle(peticion('POST', { accion: 'generar', prompt: 'Curso de ciberseguridad para todos' }), { ...ENV, ANTHROPIC_API_KEY: '' }, entorno().fetchImpl);
  assert.equal(sinClave.status, 503); assert.equal((await handle(peticion('POST', { accion: 'generar', prompt: 'corto' }), ENV, entorno().fetchImpl)).status, 400);
});
test('endpoint: guardar vuelve a validar y crea el borrador con pesos y origen', async () => {
  const { fetchImpl, llamadas } = entorno(), r = await handle(peticion('POST', { accion: 'guardar', curso: CURSO(), origen: { tipo: 'ia', modelo: 'claude-sonnet-5-5', prompt_sha256: 'a'.repeat(64), otro: 'x' } }), ENV, fetchImpl);
  assert.equal(r.status, 201); assert.deepEqual(await r.json(), { id: '11111111-1111-4111-8111-111111111111', estado: 'borrador' });
  const spec = llamadas.find((x) => x[0] === 'curso_ia_guarda')[1].spec; assert.equal(spec.origen.modelo, 'claude-sonnet-5-5'); assert.equal(spec.origen.otro, undefined); assert.equal(spec.examen.peso, 50);
  const malo = CURSO(); malo.modulos[0].unidades[0].bloques = [{ script: 'x' }];
  const r2 = await handle(peticion('POST', { accion: 'guardar', curso: malo }), ENV, fetchImpl); assert.equal(r2.status, 422);
  const v = await handle(peticion('POST', { accion: 'validar', curso: CURSO() }), ENV, fetchImpl); assert.equal(v.status, 200);
  assert.equal((await handle(peticion('GET'), ENV, fetchImpl).then((x) => x.json())).ia, true);
});
