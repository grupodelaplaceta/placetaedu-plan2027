// Correccion automatica de LAB-EXC-01 (presupuesto de una jornada deportiva). Rubrica de 100 puntos
// (la del documento original sumaba 95: "Formato y presentacion" pasa de 5 a 10 e incluye diferenciar ingresos y gastos).
// No basta con escribir las cifras: el servidor recalcula el libro, exige formulas y cambia datos de entrada
// (mas inscripciones y un alquiler mucho mas caro) para comprobar que totales, saldo y estado se actualizan solos.
import { evaluador, funciones, operadores, referencias } from './formulas.mjs';
import { leeLibro } from './xlsx.mjs';

export const LAB = 'LAB-EXC-01';
export const INGRESOS = [['Inscripciones', /inscrip/, 30, 6], ['Patrocinador A', /patrocin\w*\s*a$/, 1, 100], ['Patrocinador B', /patrocin\w*\s*b$/, 1, 75], ['Donaciones', /donac/, 1, 50]];
export const GASTOS = [['Alquiler de instalaciones', /alquiler/, 1, 80], ['Material deportivo', /material/, 1, 65], ['Agua', /^agua/, 30, 0.5], ['Medallas', /medall/, 30, 1.5], ['Publicidad', /publicid/, 1, 25], ['Alimentación', /aliment/, 30, 2]];
const suma = (l) => l.reduce((s, [, , u, p]) => s + u * p, 0);
export const ESPERADO = { ingresos: suma(INGRESOS), gastos: suma(GASTOS) };   // 405 y 290
ESPERADO.saldo = ESPERADO.ingresos - ESPERADO.gastos;                        // 115
ESPERADO.porcentaje = ESPERADO.gastos / ESPERADO.ingresos;                   // 0,7160...
// Escenario de control: 40 inscripciones y alquiler de 400 euros.
const CONTROL = { ingresos: ESPERADO.ingresos + 10 * 6, gastos: ESPERADO.gastos + 320 };
CONTROL.saldo = CONTROL.ingresos - CONTROL.gastos;
CONTROL.porcentaje = CONTROL.gastos / CONTROL.ingresos;

const norm = (s) => String(s ?? '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase().replace(/\s+/g, ' ').trim();
const cerca = (a, b, tol = 0.006) => typeof a === 'number' && Math.abs(a - b) <= tol;
const esPct = (v, p) => cerca(v, p, 0.0006) || cerca(v, p * 100, 0.06);
const fila = (ref) => Number(/\d+$/.exec(ref)[0]);
const MONEDA = (c) => /€|\[\$|"\$"|\$|eur/i.test(c.formato) || [5, 6, 7, 8, 44].includes(c.nf);
const PORCENTAJE = (c) => /%/.test(c.formato) || [9, 10].includes(c.nf);

function buscaHoja(libro, re) { return libro.hojas.find((h) => re.test(norm(h.nombre))); }

// Busca cada concepto en su hoja: fila con el nombre, unidades y precio, y un importe calculado con formula.
function registros(libro, ev, hoja, lista) {
  const out = [];
  for (const [nombre, re, u, p] of lista) {
    const r = { nombre, encontrado: false, datos: false, formula: false, celdaTotal: null, celdas: {} };
    if (hoja) {
      const etiqueta = [...hoja.celdas.values()].find((c) => typeof c.valor === 'string' && !c.formula && re.test(norm(c.valor)));
      if (etiqueta) {
        r.encontrado = true;
        const misma = [...hoja.celdas.values()].filter((c) => fila(c.ref) === fila(etiqueta.ref) && c !== etiqueta);
        const valores = misma.map((c) => ({ c, v: ev.valor(hoja.nombre, c.ref) }));
        const uc = valores.find((x) => !x.c.formula && cerca(x.v, u, 0.0001)), pc = valores.find((x) => !x.c.formula && x !== uc && cerca(x.v, p, 0.0001));
        r.datos = Boolean(uc && pc);
        if (uc) r.celdas.unidades = uc.c.ref;
        if (pc) r.celdas.precio = pc.c.ref;
        const tot = valores.find((x) => x.c.formula && cerca(x.v, u * p) && referencias(x.c.formula).length >= (u === 1 ? 1 : 2));
        if (tot) { r.celdaTotal = tot.c; r.formula = operadores(tot.c.formula).has('*') || funciones(tot.c.formula).has('PRODUCT') || u === 1; }
      }
    }
    out.push(r);
  }
  return out;
}

export function corrige(buf) {
  const libro = leeLibro(buf);
  const ev = evaluador(libro);
  const criterios = [];
  const pon = (id, texto, max, puntos, detalle) => criterios.push({ id, criterio: texto, max, puntos: Math.round(Math.max(0, Math.min(max, puntos)) * 100) / 100, detalle });

  const hI = buscaHoja(libro, /ingres/), hG = buscaHoja(libro, /gast/), hR = buscaHoja(libro, /resum/);
  const hojasOk = [hI, hG, hR].filter(Boolean).length;
  pon('hojas', 'Existencia de las tres hojas', 10, hojasOk === 3 ? 10 : hojasOk * 3,
    hojasOk === 3 ? 'Ingresos, Gastos y Resumen.' : `Faltan hojas: ${[!hI && 'Ingresos', !hG && 'Gastos', !hR && 'Resumen'].filter(Boolean).join(', ')}.`);

  const ri = registros(libro, ev, hI, INGRESOS), rg = registros(libro, ev, hG, GASTOS);
  const faltan = (rs) => rs.filter((r) => !r.datos).map((r) => r.nombre);
  pon('ingresos', 'Registro correcto de ingresos', 10, 10 * ri.filter((r) => r.datos).length / ri.length,
    faltan(ri).length ? `Revisa unidades o precio de: ${faltan(ri).join(', ')}.` : 'Los cuatro ingresos están bien registrados.');
  pon('gastos', 'Registro correcto de gastos', 10, 10 * rg.filter((r) => r.datos).length / rg.length,
    faltan(rg).length ? `Revisa unidades o precio de: ${faltan(rg).join(', ')}.` : 'Los seis gastos están bien registrados.');
  const todos = [...ri, ...rg], conFormula = todos.filter((r) => r.formula);
  pon('importes', 'Fórmulas de importes (unidades × precio)', 15, 15 * conFormula.length / todos.length,
    conFormula.length === todos.length ? 'Todos los importes se calculan con fórmula.' : `Sin fórmula de importe: ${todos.filter((r) => !r.formula).map((r) => r.nombre).join(', ')}.`);

  // Escenario de control: cambia datos de entrada y recalcula.
  const cambios = new Map();
  const ins = ri[0], alq = rg[0];
  const control = Boolean(hI && hG && ins.celdas.unidades && alq.celdas.precio);
  if (control) { cambios.set(`${hI.nombre.toLowerCase()}!${ins.celdas.unidades}`, 40); cambios.set(`${hG.nombre.toLowerCase()}!${alq.celdas.precio}`, 400); }
  const ev2 = evaluador(libro, cambios);

  const celdas = libro.hojas.flatMap((h) => [...h.celdas.values()].filter((c) => c.formula).map((c) => ({ h, c, v: ev.valor(h.nombre, c.ref), v2: ev2.valor(h.nombre, c.ref) })));
  const prefiere = (l) => l.sort((a, b) => (b.h === hR) - (a.h === hR))[0];
  const indicador = (id, texto, max, objetivo, control2, cmp, extra = () => true) => {
    const cand = celdas.filter((x) => cmp(x.v, objetivo) && referencias(x.c.formula).length);
    const vivas = cand.filter((x) => !control || cmp(x.v2, control2));
    const mejor = prefiere(vivas.filter((x) => extra(x))) || prefiere(vivas);
    let puntos = 0, detalle;
    if (mejor && extra(mejor)) { puntos = max; detalle = `Correcto (${mejor.h.nombre}!${mejor.c.ref}).`; }
    else if (mejor) { puntos = max / 2; detalle = `El resultado es correcto en ${mejor.h.nombre}!${mejor.c.ref}, pero no usa la función pedida.`; }
    else if (cand.length) detalle = 'El resultado coincide, pero no se actualiza al cambiar los datos: revisa que la fórmula apunte a las celdas de importes.';
    else detalle = 'No se encuentra una fórmula con el resultado esperado. Un valor escrito a mano no puntúa.';
    pon(id, texto, max, puntos, detalle);
    return mejor;
  };
  const conSuma = (x) => funciones(x.c.formula).has('SUM');
  const tI = indicador('total_ingresos', 'Cálculo de ingresos totales (SUMA)', 10, ESPERADO.ingresos, CONTROL.ingresos, cerca, conSuma);
  const tG = indicador('total_gastos', 'Cálculo de gastos totales (SUMA)', 10, ESPERADO.gastos, CONTROL.gastos, cerca, conSuma);
  const tS = indicador('saldo', 'Cálculo del saldo', 10, ESPERADO.saldo, CONTROL.saldo, cerca);
  const tP = indicador('porcentaje', 'Porcentaje de gasto', 5, ESPERADO.porcentaje, CONTROL.porcentaje, esPct);

  // SI: debe decir Superavit ahora y Deficit con los datos de control.
  const si = celdas.filter((x) => funciones(x.c.formula).has('IF') && /super[aá]vit/i.test(String(x.v)));
  const siVivo = si.find((x) => !control || /d[eé]ficit/i.test(String(x.v2)));
  pon('si', 'Función SI para el estado económico', 5, siVivo ? 5 : si.length ? 2.5 : 0,
    siVivo ? 'Muestra «Superávit» y cambia a «Déficit» cuando el saldo es negativo.' : si.length ? 'Muestra «Superávit», pero no cambia a «Déficit» con un saldo negativo: revisa la condición.' : 'Falta una fórmula con SI que muestre «Superávit» o «Déficit».');

  const graficos = libro.hojas.flatMap((h) => h.graficos).filter((g) => g.series > 0);
  pon('grafico', 'Gráfico comparativo de ingresos y gastos', 5, graficos.length ? 5 : 0, graficos.length ? 'Hay un gráfico con datos.' : 'No se encuentra ningún gráfico con series de datos.');

  const importes = [tI, tG, tS, ...todos.map((r) => r.celdaTotal && { c: r.celdaTotal })].filter(Boolean);
  const moneda = importes.length && importes.filter((x) => MONEDA(x.c)).length / importes.length >= 0.6;
  const pct = tP ? PORCENTAJE(tP.c) : celdas.some((x) => esPct(x.v, ESPERADO.porcentaje) && PORCENTAJE(x.c));
  const colores = (h) => new Set(h ? [...h.celdas.values()].map((c) => c.relleno).filter(Boolean) : []);
  const ci = colores(hI), cg = colores(hG);
  const distintos = ci.size > 0 && cg.size > 0 && [...ci].some((x) => !cg.has(x));
  pon('formato', 'Formato y presentación', 10, (moneda ? 4 : 0) + (pct ? 3 : 0) + (distintos ? 3 : 0),
    [moneda ? 'Importes en formato moneda.' : 'Aplica formato moneda (€) a los importes.', pct ? 'Porcentaje con formato %.' : 'Aplica formato porcentaje al porcentaje de gasto.',
      distintos ? 'Ingresos y gastos se distinguen con colores.' : 'Usa colores de relleno distintos para ingresos y gastos.'].join(' '));

  const nota = Math.round(criterios.reduce((s, c) => s + c.puntos, 0) * 100) / 100;
  const nivel = nota >= 95 ? 'excelente' : nota >= 85 ? 'notable' : nota >= 70 ? 'satisfactorio' : nota >= 50 ? 'superado' : 'no superado';
  return { lab: LAB, nota, superado: nota >= 50, nivel, control, criterios };
}
