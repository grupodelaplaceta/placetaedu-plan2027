// Esquema, validacion y normalizacion de un curso generado (por IA o pegado). Sin dependencias.
// Todo lo que llega, venga de una IA o de una persona, se trata como entrada no confiable (DEVAI Art. 12 y 14):
// solo se admiten los tipos y bloques de abajo, con limites de tamano, y los textos se muestran siempre como texto.

export const TIPOS = { teoria: 'theory', video: 'video', imagenes: 'image', laboratorio: 'lab', cuestionario: 'quiz' };
export const ETIQUETA = { teoria: 'Teoría', video: 'Vídeo', imagenes: 'Imágenes', laboratorio: 'Laboratorio', cuestionario: 'Cuestionario' };
export const DIAGRAMAS = { flujo: [2, 8], estrella: [4, 9], anillo: [3, 8], bus: [2, 8], jerarquia: [3, 9] };
export const LIMITES = { modulos: 12, unidadesPorModulo: 12, unidades: 60, bloques: 40, preguntasCuestionario: [3, 15], preguntasExamen: [8, 100] };

const CTRL = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g;
const texto = (v, min, max, que, err) => {
  if (typeof v !== 'string') { err.push(`${que}: debe ser texto`); return ''; }
  const t = v.replace(CTRL, '').trim();
  if (t.length < min || t.length > max) err.push(`${que}: entre ${min} y ${max} caracteres`);
  return t;
};
const lista = (v, min, max, que, err, cada) => {
  if (!Array.isArray(v) || v.length < min || v.length > max) { err.push(`${que}: de ${min} a ${max} elementos`); return []; }
  return v.map((x, i) => cada(x, `${que} ${i + 1}`));
};
const entero = (v, min, max, que, err) => {
  if (!Number.isInteger(v) || v < min || v > max) { err.push(`${que}: entero entre ${min} y ${max}`); return min; }
  return v;
};

function bloque(b, que, err) {
  if (!b || typeof b !== 'object' || Array.isArray(b)) { err.push(`${que}: bloque no válido`); return {}; }
  const claves = Object.keys(b);
  if (claves.length !== 1) { err.push(`${que}: un bloque tiene una sola clave`); return {}; }
  const [k] = claves, v = b[k];
  switch (k) {
    case 'h': return { h: texto(v, 1, 160, `${que} (h)`, err) };
    case 'p': return { p: texto(v, 1, 3000, `${que} (p)`, err) };
    case 'aviso': return { aviso: texto(v, 1, 600, `${que} (aviso)`, err) };
    case 'ul': return { ul: lista(v, 1, 20, `${que} (ul)`, err, (x, q) => texto(x, 1, 400, q, err)) };
    case 'ol': return { ol: lista(v, 1, 20, `${que} (ol)`, err, (x, q) => texto(x, 1, 400, q, err)) };
    case 'codigo': return { codigo: { lenguaje: texto(v?.lenguaje ?? 'texto', 1, 20, `${que} (lenguaje)`, err), texto: texto(v?.texto, 1, 3000, `${que} (código)`, err) } };
    case 'tabla': {
      const cabecera = lista(v?.cabecera, 2, 6, `${que} (cabecera)`, err, (x, q) => texto(x, 1, 80, q, err));
      return { tabla: { cabecera, filas: lista(v?.filas, 1, 20, `${que} (filas)`, err, (f, q) => lista(f, cabecera.length, cabecera.length, q, err, (x, c) => texto(x, 0, 200, c, err))) } };
    }
    case 'video': return { video: {
      titulo: texto(v?.titulo, 3, 160, `${que} (título del vídeo)`, err), duracion_min: entero(v?.duracion_min, 1, 60, `${que} (duración)`, err),
      guion: texto(v?.guion, 20, 6000, `${que} (guion)`, err), transcripcion: texto(v?.transcripcion, 20, 6000, `${que} (transcripción)`, err) } };
    case 'diagrama': {
      const tipo = Object.hasOwn(DIAGRAMAS, v?.tipo) ? v.tipo : (err.push(`${que} (diagrama): tipo ${Object.keys(DIAGRAMAS).join(', ')}`), 'flujo');
      const [mn, mx] = DIAGRAMAS[tipo];
      return { diagrama: { tipo, titulo: texto(v?.titulo, 3, 120, `${que} (título del diagrama)`, err), alt: texto(v?.alt, 10, 400, `${que} (texto alternativo)`, err),
        nodos: lista(v?.nodos, mn, mx, `${que} (nodos)`, err, (x, q) => texto(x, 1, 30, q, err)) } };
    }
    case 'laboratorio': return { laboratorio: {
      objetivo: texto(v?.objetivo, 10, 500, `${que} (objetivo)`, err),
      materiales: lista(v?.materiales ?? [], 0, 10, `${que} (materiales)`, err, (x, q) => texto(x, 1, 200, q, err)),
      pasos: lista(v?.pasos, 2, 15, `${que} (pasos)`, err, (x, q) => texto(x, 5, 500, q, err)),
      entrega: texto(v?.entrega, 10, 500, `${que} (entrega)`, err),
      criterios: lista(v?.criterios, 2, 8, `${que} (criterios)`, err, (x, q) => texto(x, 5, 300, q, err)) } };
    default: err.push(`${que}: bloque «${String(k).slice(0, 20)}» no admitido`); return {};
  }
}

function pregunta(q, que, err) {
  const o = lista(q?.o, 2, 6, `${que} (opciones)`, err, (x, c) => texto(x, 1, 300, c, err));
  if (new Set(o.map((x) => x.toLowerCase())).size !== o.length) err.push(`${que}: opciones repetidas`);
  return { p: texto(q?.p, 5, 500, `${que} (enunciado)`, err), o, ok: entero(q?.ok, 0, Math.max(o.length - 1, 0), `${que} (respuesta correcta)`, err), e: texto(q?.e, 5, 600, `${que} (explicación)`, err) };
}

function unidad(u, que, err) {
  const tipo = Object.hasOwn(TIPOS, u?.tipo) ? u.tipo : (err.push(`${que}: tipo ${Object.keys(TIPOS).join(', ')}`), 'teoria');
  const titulo = texto(u?.titulo, 1, 200, `${que} (título)`, err);
  if (tipo === 'cuestionario') {
    const [mn, mx] = LIMITES.preguntasCuestionario;
    return { tipo, titulo, preguntas: lista(u?.preguntas, mn, mx, `${que} (preguntas)`, err, (q, c) => pregunta(q, c, err)) };
  }
  const bloques = lista(u?.bloques, 1, LIMITES.bloques, `${que} (bloques)`, err, (b, c) => bloque(b, c, err));
  const exige = { video: 'video', imagenes: 'diagrama', laboratorio: 'laboratorio' }[tipo];
  if (exige && !bloques.some((b) => b[exige])) err.push(`${que}: una unidad de ${tipo} necesita un bloque «${exige}»`);
  if (!exige && bloques.some((b) => b.video || b.laboratorio)) err.push(`${que}: los bloques «video» y «laboratorio» van en unidades de ese tipo`);
  return { tipo, titulo, bloques };
}

// Devuelve { ok, curso, errores }. «curso» es la version limpia (mismo formato que la entrada).
export function validaCurso(entrada) {
  const err = [];
  if (!entrada || typeof entrada !== 'object' || Array.isArray(entrada)) return { ok: false, curso: null, errores: ['El curso debe ser un objeto'] };
  const c = {
    titulo: texto(entrada.titulo, 3, 160, 'Título', err), resumen: texto(entrada.resumen, 10, 600, 'Resumen', err), descripcion: texto(entrada.descripcion ?? '', 0, 2000, 'Descripción', err),
    nivel: ['inicial', 'intermedio', 'avanzado'].includes(entrada.nivel) ? entrada.nivel : 'inicial',
    horas: entero(entrada.horas, 1, 200, 'Horas', err),
    objetivos: lista(entrada.objetivos, 3, 8, 'Objetivos', err, (x, q) => texto(x, 5, 200, q, err)),
    modulos: lista(entrada.modulos, 1, LIMITES.modulos, 'Módulos', err, (m, q) => ({
      titulo: texto(m?.titulo, 1, 200, `${q} (título)`, err),
      unidades: lista(m?.unidades, 1, LIMITES.unidadesPorModulo, `${q} (unidades)`, err, (u, c2) => unidad(u, c2, err))
    }))
  };
  if (c.modulos.reduce((n, m) => n + m.unidades.length, 0) > LIMITES.unidades) err.push(`Demasiadas unidades (máximo ${LIMITES.unidades})`);
  if (entrada.examen != null) {
    const x = entrada.examen, [mn, mx] = LIMITES.preguntasExamen;
    const preguntas = lista(x.preguntas, mn, mx, 'Examen (preguntas)', err, (q, k) => pregunta(q, k, err));
    c.examen = { minutos: entero(x.minutos, 5, 180, 'Examen (minutos)', err), por_intento: entero(x.por_intento, 5, preguntas.length || 5, 'Examen (preguntas por intento)', err),
      intentos: entero(x.intentos, 1, 3, 'Examen (intentos)', err), preguntas };
  }
  return { ok: err.length === 0, curso: err.length ? null : c, errores: err.slice(0, 12) };
}

export const slugDe = (titulo, sufijo) => `${String(titulo).normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 70).replace(/-+$/, '') || 'curso'}-${sufijo}`;

// Pasa del curso validado al formato que guarda la base: tipos internos, pesos que suman 100 y temario del catalogo.
export function aGuardar(curso, sufijo, origen = {}) {
  const evaluables = curso.modulos.flatMap((m) => m.unidades).filter((u) => ['cuestionario', 'laboratorio'].includes(u.tipo)).length;
  const examen = curso.examen ? 50 : 0, reparto = evaluables ? Math.floor(((100 - examen) / evaluables) * 100) / 100 : 0;
  let resto = Math.round((100 - examen - reparto * evaluables) * 100) / 100, vistas = 0;
  const pesoDe = (u) => {
    if (!['cuestionario', 'laboratorio'].includes(u.tipo)) return 0;
    vistas += 1;
    return vistas === evaluables ? Math.round((reparto + resto) * 100) / 100 : reparto;
  };
  const modulos = curso.modulos.map((m) => ({ titulo: m.titulo, unidades: m.unidades.map((u) => ({ ...u, kind: TIPOS[u.tipo], peso: pesoDe(u) })) }));
  if (!evaluables && !examen) resto = 0;
  return {
    slug: slugDe(curso.titulo, sufijo), titulo: curso.titulo, resumen: curso.resumen, horas: curso.horas, objetivos: curso.objetivos,
    descripcion: `${curso.descripcion ? `${curso.descripcion}\n\n` : ''}Borrador generado con IA: pendiente de revisión pedagógica antes de publicarse.`.slice(0, 2300),
    temario: modulos.map((m) => ({ title: m.titulo, units: m.unidades.map((u) => ({ title: u.titulo, kind: ETIQUETA[u.tipo] })) })),
    modulos, ...(curso.examen ? { examen: { ...curso.examen, peso: examen } } : {}), origen
  };
}
