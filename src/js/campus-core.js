// Logica del campus sin DOM, para poder probarla.
export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// "#curso/<id>" o "#curso/<id>/<actividad>". Cualquier otra cosa lleva al inicio.
export function ruta(hash) {
  const [vista, a, b] = String(hash || '').replace(/^#/, '').split('/');
  if (vista === 'examen' && UUID.test(a || '')) return { vista, curso: a };
  if (vista === 'curso' && UUID.test(a || '')) return { vista, curso: a, actividad: UUID.test(b || '') ? b : null };
  return { vista: ['avisos', 'calendario', 'certificados', 'catalogo', 'instructor', 'admin', 'cuenta'].includes(vista) ? vista : 'inicio' };
}
export function progreso(actividades, hechas) {
  const req = actividades.filter((a) => a.required !== false), n = req.filter((a) => hechas.has(a.id)).length;
  return { hechas: n, total: req.length, pct: req.length ? Math.round((n * 100) / req.length) : 0 };
}
export const siguiente = (actividades, hechas) => actividades.find((a) => !hechas.has(a.id)) || actividades[0] || null;
export const num = (n) => String(Number(n)).replace('.', ',');
export function resumenNota(g) {
  if (!g || g.passing_grade == null || !Number(g.graded_weight)) return 'Todavía no tienes actividades calificadas.';
  const base = `Media ${g.complete ? 'final' : 'provisional'}: ${num(g.average)} sobre 100 (mínimo ${num(g.passing_grade)}).`;
  return base + (g.passed ? ' Curso aprobado.' : g.complete ? ' No alcanzas los mínimos.' : '');
}

export const reloj = (ms) => { const s = Math.max(0, Math.ceil(ms / 1000)); return `${String(Math.floor(s / 60)).padStart(2, '0')}:${String(s % 60).padStart(2, '0')}`; };
// Intento abierto y dentro de plazo, y cuantos quedan (el abierto ya cuenta como usado).
export function estadoExamen(examen, intentos, ahora = Date.now()) {
  const abierto = intentos.find((i) => i.status === 'in_progress' && Date.parse(i.deadline_at) > ahora) || null;
  return { abierto, quedan: Math.max(0, examen.max_attempts - intentos.length) };
}

// Preguntas en texto: bloques separados por una linea en blanco; la primera linea es el enunciado,
// "-" marca una opcion incorrecta y "*" la correcta.
export function leePreguntas(texto) {
  const bloques = String(texto || '').split(/\n\s*\n/).map((b) => b.split('\n').map((l) => l.trim()).filter(Boolean)).filter((b) => b.length);
  if (!bloques.length) return { error: 'Escribe al menos una pregunta.' };
  const preguntas = [];
  for (const [i, [prompt, ...lineas]] of bloques.entries()) {
    const mal = (m) => ({ error: `Pregunta ${i + 1}: ${m}` });
    if (/^[-*]/.test(prompt)) return mal('falta el enunciado.');
    if (lineas.some((l) => !/^[-*]\s*\S/.test(l))) return mal('cada opción empieza por «-» o «*».');
    if (lineas.length < 2 || lineas.length > 6) return mal('necesita de 2 a 6 opciones.');
    if (lineas.filter((l) => l[0] === '*').length !== 1) return mal('marca exactamente una correcta con «*».');
    preguntas.push({ prompt, options: lineas.map((l) => l.slice(1).trim()), correct: lineas.findIndex((l) => l[0] === '*') });
  }
  return { preguntas };
}
