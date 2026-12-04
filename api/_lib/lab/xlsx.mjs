// Lectura segura de libros .xlsx (Office Open XML) sin dependencias: ZIP + XML de hojas, estilos y graficos.
// Limites contra archivos maliciosos: tamano, numero de entradas y tamano descomprimido.
import { inflateRawSync } from 'node:zlib';

export const LIMITES = { archivo: 2 * 1024 * 1024, entradas: 400, descomprimido: 24 * 1024 * 1024, celdas: 20000 };
const error = (codigo) => Object.assign(new Error(codigo), { codigo });

export function descomprime(buf) {
  if (!Buffer.isBuffer(buf) || buf.length < 22) throw error('no_es_xlsx');
  if (buf.length > LIMITES.archivo) throw error('archivo_grande');
  let fin = -1;
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 22 - 65535); i--) if (buf.readUInt32LE(i) === 0x06054b50) { fin = i; break; }
  if (fin < 0) throw error('no_es_xlsx');
  const total = buf.readUInt16LE(fin + 10), dirOff = buf.readUInt32LE(fin + 16);
  if (total > LIMITES.entradas) throw error('demasiadas_entradas');
  const archivos = new Map();
  let p = dirOff, usado = 0;
  for (let n = 0; n < total; n++) {
    if (p + 46 > buf.length || buf.readUInt32LE(p) !== 0x02014b50) throw error('zip_danado');
    const metodo = buf.readUInt16LE(p + 10), comp = buf.readUInt32LE(p + 20), real = buf.readUInt32LE(p + 24);
    const ln = buf.readUInt16LE(p + 28), le = buf.readUInt16LE(p + 30), lc = buf.readUInt16LE(p + 32), off = buf.readUInt32LE(p + 42);
    const nombre = buf.toString('utf8', p + 46, p + 46 + ln);
    p += 46 + ln + le + lc;
    if (nombre.endsWith('/')) continue;
    if (off + 30 > buf.length || buf.readUInt32LE(off) !== 0x04034b50) throw error('zip_danado');
    const ini = off + 30 + buf.readUInt16LE(off + 26) + buf.readUInt16LE(off + 28);
    if (ini + comp > buf.length) throw error('zip_danado');
    usado += real;
    if (real > LIMITES.descomprimido || usado > LIMITES.descomprimido) throw error('archivo_grande');
    archivos.set(nombre, { metodo, ini, comp, real });
  }
  const lee = (nombre) => {
    const e = archivos.get(nombre);
    if (!e) return null;
    const datos = buf.subarray(e.ini, e.ini + e.comp);
    if (e.metodo === 0) return datos.toString('utf8');
    if (e.metodo !== 8) throw error('zip_no_soportado');
    try { return inflateRawSync(datos, { maxOutputLength: Math.max(e.real, 1) + 1024 }).toString('utf8'); } catch { throw error('zip_danado'); }
  };
  return { nombres: [...archivos.keys()], lee };
}

const ENT = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" };
export const desescapa = (s) => s.replace(/&(#x[0-9a-f]+|#\d+|\w+);/gi, (m, e) => e[0] === '#' ? String.fromCodePoint(e[1].toLowerCase() === 'x' ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10)) : (ENT[e] ?? m));
const attrs = (s) => { const o = {}; for (const m of s.matchAll(/([\w:]+)="([^"]*)"/g)) o[m[1]] = desescapa(m[2]); return o; };
const texto = (xml) => [...xml.matchAll(/<(?:\w+:)?t(?:\s[^>]*)?>([\s\S]*?)<\/(?:\w+:)?t>/g)].map((m) => desescapa(m[1])).join('');
const resuelve = (base, destino) => {
  if (destino.startsWith('/')) return destino.slice(1);
  const partes = base.split('/').slice(0, -1);
  for (const s of destino.split('/')) { if (s === '..') partes.pop(); else if (s !== '.') partes.push(s); }
  return partes.join('/');
};
const relaciones = (zip, parte) => {
  const ruta = parte.replace(/([^/]+)$/, '_rels/$1.rels'), xml = zip.lee(ruta) || '';
  return [...xml.matchAll(/<Relationship\b([^>]*)\/?>/g)].map((m) => attrs(m[1])).map((r) => ({ ...r, ruta: r.TargetMode === 'External' ? null : resuelve(parte, r.Target) }));
};

export const col = (letras) => [...letras].reduce((n, c) => n * 26 + c.charCodeAt(0) - 64, 0);
export const letras = (n) => { let s = ''; while (n > 0) { const r = (n - 1) % 26; s = String.fromCharCode(65 + r) + s; n = Math.floor((n - 1) / 26); } return s; };

// Desplaza las referencias relativas de una formula compartida (las que no llevan $).
export function desplaza(formula, df, dc) {
  return formula.replace(/("[^"]*")|((?:'[^']+'|[A-Za-z_][\w.]*)!)?(\$?)([A-Z]{1,3})(\$?)(\d+)(?![\w(])/g, (m, cad, hoja = '', dcol, c, dfila, f) => {
    if (cad) return cad;
    return `${hoja}${dcol}${dcol ? c : letras(col(c) + dc)}${dfila}${dfila ? f : Number(f) + df}`;
  });
}

export function leeLibro(buf) {
  const zip = descomprime(buf);
  const libro = zip.lee('xl/workbook.xml');
  if (!libro) throw error('no_es_xlsx');
  const rels = relaciones(zip, 'xl/workbook.xml');
  const compartidas = [...(zip.lee('xl/sharedStrings.xml') || '').matchAll(/<si>([\s\S]*?)<\/si>/g)].map((m) => texto(m[1]));
  const estilos = zip.lee('xl/styles.xml') || '';
  const formatos = new Map([...estilos.matchAll(/<numFmt\b([^>]*)\/?>/g)].map((m) => attrs(m[1])).map((a) => [Number(a.numFmtId), a.formatCode || '']));
  const xfs = (/<cellXfs\b[^>]*>([\s\S]*?)<\/cellXfs>/.exec(estilos)?.[1] || '').match(/<xf\b[^>]*?(?:\/>|>[\s\S]*?<\/xf>)/g) || [];
  const fmtXf = xfs.map((x) => Number(attrs(x.slice(0, x.indexOf('>'))).numFmtId || 0));
  // Relleno de cada estilo (color de fondo), para comprobar que ingresos y gastos se distinguen a simple vista.
  const rellenos = ((/<fills\b[^>]*>([\s\S]*?)<\/fills>/.exec(estilos)?.[1] || '').match(/<fill>[\s\S]*?<\/fill>|<fill\/>/g) || [])
    .map((f) => /patternType="(?!none)(?!gray125)\w+"/.test(f) ? (/<fgColor\b([^>]*)\/?>/.exec(f)?.[1] || 'solido').trim() : null);
  const rellXf = xfs.map((x) => rellenos[Number(attrs(x.slice(0, x.indexOf('>'))).fillId || 0)] || null);
  const hojas = [];
  let celdasTotales = 0;
  for (const m of libro.matchAll(/<sheet\b([^>]*)\/?>/g)) {
    const a = attrs(m[1]), id = a['r:id'] || Object.entries(a).find(([k]) => k.endsWith(':id'))?.[1];
    const parte = rels.find((r) => r.Id === id)?.ruta;
    const xml = parte ? zip.lee(parte) : null;
    if (!xml) continue;
    const celdas = new Map(), compartidasF = new Map();
    for (const c of xml.matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
      if (++celdasTotales > LIMITES.celdas) throw error('demasiadas_celdas');
      const at = attrs(c[1]), cuerpo = c[2] || '', ref = at.r;
      if (!ref) continue;
      const [, cl, fl] = /^([A-Z]+)(\d+)$/.exec(ref) || [];
      const fm = /<f\b([^>]*?)(?:\/>|>([\s\S]*?)<\/f>)/.exec(cuerpo);
      let formula = null;
      if (fm) {
        const fa = attrs(fm[1]);
        formula = fm[2] != null ? desescapa(fm[2]) : null;
        if (fa.t === 'shared' && fa.si != null) {
          if (formula) compartidasF.set(fa.si, { formula, fila: Number(fl), col: col(cl) });
          else { const b = compartidasF.get(fa.si); if (b) formula = desplaza(b.formula, Number(fl) - b.fila, col(cl) - b.col); }
        }
      }
      const vm = /<v>([\s\S]*?)<\/v>/.exec(cuerpo);
      let valor = null;
      if (at.t === 's') valor = vm ? compartidas[Number(vm[1])] ?? '' : null;
      else if (at.t === 'inlineStr') valor = texto(cuerpo);
      else if (at.t === 'str') valor = vm ? desescapa(vm[1]) : null;
      else if (at.t === 'b') valor = vm ? vm[1] === '1' : null;
      else if (at.t === 'e') valor = vm ? { error: desescapa(vm[1]) } : null;
      else if (vm) valor = Number(vm[1]);
      const nf = fmtXf[Number(at.s || 0)] ?? 0;
      celdas.set(ref, { ref, formula, valor, formato: formatos.get(nf) ?? FORMATOS_BASE[nf] ?? '', nf, relleno: rellXf[Number(at.s || 0)] ?? null });
    }
    const dibujos = relaciones(zip, parte).filter((r) => /\/drawing$/.test(r.Type)).map((r) => r.ruta);
    const graficos = dibujos.flatMap((d) => relaciones(zip, d).filter((r) => /\/chart$/.test(r.Type)).map((r) => zip.lee(r.ruta) || '')).filter(Boolean)
      .map((g) => ({ series: (g.match(/<(?:\w+:)?ser>/g) || []).length, refs: [...g.matchAll(/<(?:\w+:)?f>([\s\S]*?)<\/(?:\w+:)?f>/g)].map((x) => desescapa(x[1])) }));
    hojas.push({ nombre: a.name, celdas, graficos });
  }
  if (!hojas.length) throw error('no_es_xlsx');
  return { hojas };
}

// Formatos integrados de Excel que importan aqui (los de moneda e porcentaje).
export const FORMATOS_BASE = { 5: '"$"#,##0_);("$"#,##0)', 6: '"$"#,##0_);[Red]("$"#,##0)', 7: '"$"#,##0.00_);("$"#,##0.00)', 8: '"$"#,##0.00_);[Red]("$"#,##0.00)', 9: '0%', 10: '0.00%', 44: '_("$"* #,##0.00_)' };
