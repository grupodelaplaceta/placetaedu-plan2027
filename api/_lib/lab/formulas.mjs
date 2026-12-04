// Evaluador de formulas de hoja de calculo (subconjunto): el servidor recalcula el libro el mismo, sin fiarse de los
// valores guardados, y puede cambiar datos de entrada para comprobar que las formulas responden de verdad.
// Las formulas de un .xlsx se guardan siempre en ingles y con comas (SUM, IF...), da igual el idioma del programa.
import { col } from './xlsx.mjs';

const ERR = (e) => ({ error: e });
const esError = (v) => v && typeof v === 'object' && 'error' in v;

function tokens(s) {
  const out = [];
  let i = 0;
  const re = {
    esp: /^\s+/, num: /^(\d+(\.\d*)?|\.\d+)([eE][+-]?\d+)?/, cad: /^"((?:[^"]|"")*)"/,
    ref: /^((?:'(?:[^']|'')+'|[A-Za-z_][\w.]*)!)?\$?[A-Z]{1,3}\$?\d+(:\$?[A-Z]{1,3}\$?\d+)?(?![\w(])/, fun: /^(_xlfn\.)?[A-Za-z][\w.]*(?=\()/,
    bool: /^(TRUE|FALSE)(?![\w(])/i, op: /^(<>|<=|>=|[-+*/^&=<>%(),:;])/
  };
  while (i < s.length) {
    const r = s.slice(i);
    let m;
    if ((m = re.esp.exec(r))) { i += m[0].length; continue; }
    if ((m = re.cad.exec(r))) out.push({ t: 'cad', v: m[1].replace(/""/g, '"') });
    else if ((m = re.num.exec(r))) out.push({ t: 'num', v: Number(m[0]) });
    else if ((m = re.bool.exec(r))) out.push({ t: 'bool', v: m[1].toUpperCase() === 'TRUE' });
    else if ((m = re.ref.exec(r))) out.push({ t: 'ref', v: m[0] });
    else if ((m = re.fun.exec(r))) out.push({ t: 'fun', v: m[0].replace(/^_xlfn\./, '').toUpperCase() });
    else if ((m = re.op.exec(r))) out.push({ t: 'op', v: m[0] === ';' ? ',' : m[0] });
    else throw new Error('sintaxis');
    i += m[0].length;
  }
  return out;
}

function parsea(s) {
  const tk = tokens(s);
  let i = 0;
  const ve = (v) => tk[i]?.t === 'op' && tk[i].v === v;
  const toma = (v) => { if (!ve(v)) throw new Error('sintaxis'); i++; };
  const niveles = [['=', '<>', '<', '>', '<=', '>='], ['&'], ['+', '-'], ['*', '/'], ['^']];
  const bin = (n) => {
    if (n === niveles.length) return unario();
    let a = bin(n + 1);
    while (tk[i]?.t === 'op' && niveles[n].includes(tk[i].v)) { const op = tk[i++].v; a = { op, a, b: bin(n + 1) }; }
    return a;
  };
  const unario = () => {
    if (ve('-')) { i++; return { op: 'neg', a: unario() }; }
    if (ve('+')) { i++; return unario(); }
    let x = primario();
    while (ve('%')) { i++; x = { op: '%', a: x }; }
    return x;
  };
  const primario = () => {
    const t = tk[i++];
    if (!t) throw new Error('sintaxis');
    if (t.t === 'num' || t.t === 'cad' || t.t === 'bool') return { k: t.v };
    if (t.t === 'ref') return { ref: t.v };
    if (t.t === 'fun') {
      toma('(');
      const args = [];
      if (!ve(')')) { do { args.push(bin(0)); } while (ve(',') && ++i); }
      toma(')');
      return { fn: t.v, args };
    }
    if (t.t === 'op' && t.v === '(') { const x = bin(0); toma(')'); return x; }
    throw new Error('sintaxis');
  };
  const arbol = bin(0);
  if (i !== tk.length) throw new Error('sintaxis');
  return arbol;
}

const normHoja = (h) => h.replace(/^'|'$/g, '').replace(/''/g, "'").toLowerCase();
function partesRef(ref, hojaActual) {
  const [, h, resto] = /^(?:(.*)!)?(.*)$/.exec(ref);
  const hoja = h ? normHoja(h) : hojaActual;
  const [a, b = a] = resto.replace(/\$/g, '').split(':');
  const pa = /^([A-Z]+)(\d+)$/.exec(a), pb = /^([A-Z]+)(\d+)$/.exec(b);
  return { hoja, c1: col(pa[1]), f1: Number(pa[2]), c2: col(pb[1]), f2: Number(pb[2]), rango: a !== b };
}
const aRef = (c, f) => { let s = ''; let n = c; while (n > 0) { const r = (n - 1) % 26; s = String.fromCharCode(65 + r) + s; n = Math.floor((n - 1) / 26); } return s + f; };

export const num = (v) => {
  if (esError(v)) return v;
  if (typeof v === 'number') return v;
  if (typeof v === 'boolean') return v ? 1 : 0;
  if (v == null || v === '') return 0;
  const n = Number(String(v).replace(',', '.'));
  return Number.isFinite(n) ? n : ERR('#VALUE!');
};

// libro: { hojas: [{ nombre, celdas: Map(ref -> { formula, valor }) }] }; cambios: Map('hoja!A1' -> valor) para simular otros datos.
export function evaluador(libro, cambios = new Map()) {
  const hojas = new Map(libro.hojas.map((h) => [h.nombre.toLowerCase(), h]));
  const memo = new Map(), pila = new Set();
  const valor = (hoja, ref) => {
    const clave = `${hoja}!${ref}`;
    if (cambios.has(clave)) return cambios.get(clave);
    if (memo.has(clave)) return memo.get(clave);
    const h = hojas.get(hoja);
    if (!h) return ERR('#REF!');
    const c = h.celdas.get(ref);
    if (!c) return null;
    if (!c.formula) return c.valor;
    if (pila.has(clave)) return ERR('#CIRC!');
    pila.add(clave);
    let v;
    try { v = ev(parsea(c.formula), hoja); } catch { v = ERR('#NAME?'); }
    if (Array.isArray(v)) v = v[0] ?? null;
    pila.delete(clave);
    memo.set(clave, v);
    return v;
  };
  const rango = (r, hoja) => {
    const p = partesRef(r, hoja), out = [];
    if ((p.c2 - p.c1 + 1) * (p.f2 - p.f1 + 1) > 5000) return [ERR('#REF!')];
    for (let f = Math.min(p.f1, p.f2); f <= Math.max(p.f1, p.f2); f++) for (let c = Math.min(p.c1, p.c2); c <= Math.max(p.c1, p.c2); c++) out.push(valor(p.hoja, aRef(c, f)));
    return out;
  };
  const plano = (args, hoja) => args.flatMap((a) => a.ref ? rango(a.ref, hoja).filter((v) => typeof v === 'number' || esError(v)) : [ev(a, hoja)]);
  const FN = {
    SUM: (a, h) => { const v = plano(a, h); return v.find(esError) || v.reduce((s, x) => s + num(x), 0); },
    PRODUCT: (a, h) => { const v = plano(a, h); return v.find(esError) || v.reduce((s, x) => s * num(x), 1); },
    AVERAGE: (a, h) => { const v = plano(a, h); return v.find(esError) || (v.length ? v.reduce((s, x) => s + num(x), 0) / v.length : ERR('#DIV/0!')); },
    MIN: (a, h) => { const v = plano(a, h).map(num); return v.find(esError) || (v.length ? Math.min(...v) : 0); },
    MAX: (a, h) => { const v = plano(a, h).map(num); return v.find(esError) || (v.length ? Math.max(...v) : 0); },
    COUNT: (a, h) => plano(a, h).filter((x) => typeof x === 'number').length,
    ROUND: (a, h) => { const x = num(ev(a[0], h)), d = num(ev(a[1] ?? { k: 0 }, h)); if (esError(x)) return x; const m = 10 ** d; return Math.round(x * m) / m; },
    ABS: (a, h) => { const x = num(ev(a[0], h)); return esError(x) ? x : Math.abs(x); },
    IF: (a, h) => { const c = ev(a[0], h); if (esError(c)) return c; return (typeof c === 'string' ? c !== '' : num(c) !== 0) ? ev(a[1] ?? { k: true }, h) : (a[2] ? ev(a[2], h) : false); },
    IFERROR: (a, h) => { const v = ev(a[0], h); return esError(v) ? ev(a[1], h) : v; },
    AND: (a, h) => a.every((x) => num(ev(x, h)) !== 0),
    OR: (a, h) => a.some((x) => num(ev(x, h)) !== 0),
  };
  const compara = (x, y) => (typeof x === 'string' || typeof y === 'string') ? String(x ?? '').toLowerCase().localeCompare(String(y ?? '').toLowerCase()) : num(x) - num(y);
  const ev = (n, hoja) => {
    if ('k' in n) return n.k;
    if (n.ref) return partesRef(n.ref, hoja).rango ? rango(n.ref, hoja) : valor(partesRef(n.ref, hoja).hoja, aRef(partesRef(n.ref, hoja).c1, partesRef(n.ref, hoja).f1));
    if (n.fn) { const f = FN[n.fn]; return f ? f(n.args, hoja) : ERR('#NAME?'); }
    if (n.op === 'neg') { const x = num(ev(n.a, hoja)); return esError(x) ? x : -x; }
    if (n.op === '%') { const x = num(ev(n.a, hoja)); return esError(x) ? x : x / 100; }
    let a = ev(n.a, hoja), b = ev(n.b, hoja);
    if (Array.isArray(a)) a = a[0]; if (Array.isArray(b)) b = b[0];
    if (esError(a)) return a; if (esError(b)) return b;
    if (n.op === '&') return `${a ?? ''}${b ?? ''}`;
    if (['=', '<>', '<', '>', '<=', '>='].includes(n.op)) {
      const d = compara(a, b);
      return { '=': d === 0, '<>': d !== 0, '<': d < 0, '>': d > 0, '<=': d <= 0, '>=': d >= 0 }[n.op];
    }
    const x = num(a), y = num(b);
    if (esError(x)) return x; if (esError(y)) return y;
    if (n.op === '/' && y === 0) return ERR('#DIV/0!');
    return { '+': x + y, '-': x - y, '*': x * y, '/': x / y, '^': x ** y }[n.op];
  };
  return { valor: (hoja, ref) => valor(hoja.toLowerCase(), ref) };
}

// Funciones que usa una formula (para comprobar SUM o IF) y referencias que contiene.
export const funciones = (f) => { try { return new Set(tokens(f || '').filter((t) => t.t === 'fun').map((t) => t.v)); } catch { return new Set(); } };
export const referencias = (f) => { try { return tokens(f || '').filter((t) => t.t === 'ref').map((t) => t.v); } catch { return []; } };
export const operadores = (f) => { try { return new Set(tokens(f || '').filter((t) => t.t === 'op').map((t) => t.v)); } catch { return new Set(); } };
