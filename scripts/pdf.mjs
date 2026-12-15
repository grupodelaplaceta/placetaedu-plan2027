// Generador de certificados PDF sin dependencias (A4 apaisado, colores planos, textos que se ajustan al espacio).
// Tipografias de marca: si existen en assets/fonts/ (Sora-ExtraBold.ttf, PlusJakartaSans-Regular.ttf, PlusJakartaSans-Bold.ttf)
// se incrustan (TrueType, licencia OFL); si no, se usa Helvetica estandar. Imagenes PNG RGB de assets/pdf/.
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { deflateSync, inflateSync } from 'node:zlib';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const W = 842, H = 595;
const INK = [0.149, 0.059, 0.373], PERI = [0.424, 0.459, 1], GRIS = [0.29, 0.267, 0.439], ROJO = [0.69, 0.11, 0.11];

/* ---------- Helvetica estandar (anchos AFM) ---------- */
const rg = { ' ': 278, '.': 278, ',': 278, ':': 278, ';': 278, '-': 333, '(': 333, ')': 333, '/': 278, '·': 278, '¿': 611, '?': 556, '¡': 333, '!': 278, '%': 889, '€': 556, '«': 556, '»': 556, "'": 191, '’': 222, '–': 556,
  a: 556, b: 556, c: 500, d: 556, e: 556, f: 278, g: 556, h: 556, i: 222, j: 222, k: 500, l: 222, m: 833, n: 556, o: 556, p: 556, q: 556, r: 333, s: 500, t: 278, u: 556, v: 500, w: 722, x: 500, y: 500, z: 500,
  A: 667, B: 667, C: 722, D: 722, E: 667, F: 611, G: 778, H: 722, I: 278, J: 500, K: 667, L: 556, M: 833, N: 722, O: 778, P: 667, Q: 778, R: 722, S: 667, T: 611, U: 722, V: 667, W: 944, X: 667, Y: 667, Z: 611 };
const bd = { ...rg, '?': 611, '!': 333, b: 611, d: 611, g: 611, h: 611, i: 278, j: 278, k: 556, l: 278, m: 889, n: 611, o: 611, p: 611, q: 611, r: 389, s: 556, t: 333, u: 611, v: 556, w: 778, x: 556, y: 556, z: 500, c: 556, f: 333,
  A: 722, B: 722, C: 722, D: 722, E: 667, F: 611, G: 778, H: 722, I: 278, J: 556, K: 722, L: 611, M: 833, N: 722, O: 778, P: 667, Q: 778, R: 722, S: 667, T: 611, U: 722, V: 667, W: 944, X: 667, Y: 667, Z: 611 };
const base = (c) => (/[0-9]/.test(c) ? '0' : c.normalize('NFD').replace(/[\u0300-\u036f]/g, ''));
const WIN = { '€': 0x80, '’': 0x92, '“': 0x93, '”': 0x94, '–': 0x96, '—': 0x97 };
const winBytes = (s) => Buffer.from([...s].map((c) => WIN[c] ?? (c.charCodeAt(0) < 256 ? c.charCodeAt(0) : 0x3f)));
const esc = (s) => winBytes(s).toString('latin1').replace(/[\\()]/g, '\\$&');

/* ---------- TrueType (zero-dependencias) ---------- */
function ttf(path) {
  const b = readFileSync(path);
  if (b.readUInt32BE(0) !== 0x00010000 && b.toString('latin1', 0, 4) !== 'true') throw new Error(path + ': solo TrueType con contornos glyf');
  const n = b.readUInt16BE(4), T = {};
  for (let i = 0; i < n; i++) { const o = 12 + i * 16; T[b.toString('latin1', o, o + 4)] = { off: b.readUInt32BE(o + 8), len: b.readUInt32BE(o + 12) }; }
  const head = T.head.off, hhea = T.hhea.off, hmtx = T.hmtx.off, upm = b.readUInt16BE(head + 18);
  const numHM = b.readUInt16BE(hhea + 34), numGlyphs = b.readUInt16BE(T.maxp.off + 4);
  const adv = (g) => b.readUInt16BE(hmtx + 4 * Math.min(g, numHM - 1));
  // cmap: formato 12 (3,10) o 4 (3,1) o 4 Unicode (0,*)
  const cm = T.cmap.off, nt = b.readUInt16BE(cm + 2), subs = [];
  for (let i = 0; i < nt; i++) subs.push({ p: b.readUInt16BE(cm + 4 + i * 8), e: b.readUInt16BE(cm + 6 + i * 8), o: cm + b.readUInt32BE(cm + 8 + i * 8) });
  const sub = subs.find((s) => s.p === 3 && s.e === 10) || subs.find((s) => s.p === 3 && s.e === 1) || subs.find((s) => s.p === 0);
  if (!sub) throw new Error(path + ': sin cmap Unicode');
  const fmt = b.readUInt16BE(sub.o);
  const gid = (cp) => {
    if (fmt === 12) {
      const ng = b.readUInt32BE(sub.o + 12);
      for (let i = 0; i < ng; i++) { const g = sub.o + 16 + i * 12, s = b.readUInt32BE(g), e = b.readUInt32BE(g + 4); if (cp >= s && cp <= e) return b.readUInt32BE(g + 8) + (cp - s); }
      return 0;
    }
    if (fmt !== 4) throw new Error(path + ': cmap formato ' + fmt + ' no soportado');
    const sc = b.readUInt16BE(sub.o + 6) / 2, endO = sub.o + 14, startO = endO + sc * 2 + 2, deltaO = startO + sc * 2, rangeO = deltaO + sc * 2;
    for (let i = 0; i < sc; i++) {
      if (cp > b.readUInt16BE(endO + i * 2)) continue;
      const s = b.readUInt16BE(startO + i * 2); if (cp < s) return 0;
      const ro = b.readUInt16BE(rangeO + i * 2), d = b.readInt16BE(deltaO + i * 2);
      if (ro === 0) return (cp + d) & 0xffff;
      const g = b.readUInt16BE(rangeO + i * 2 + ro + (cp - s) * 2); return g === 0 ? 0 : (g + d) & 0xffff;
    }
    return 0;
  };
  const asc = b.readInt16BE(hhea + 4), desc = b.readInt16BE(hhea + 6);
  const cap = T['OS/2'] && T['OS/2'].len >= 90 && b.readUInt16BE(T['OS/2'].off) >= 2 ? b.readInt16BE(T['OS/2'].off + 88) : Math.round(asc * 0.7);
  const sc1000 = (v) => Math.round((v * 1000) / upm);
  const name = path.replace(/^.*[\\/]/, '').replace(/\.ttf$/i, '').replace(/[^A-Za-z0-9-]/g, '');
  return { kind: 'ttf', data: b, name, upm, gid, adv, bbox: [sc1000(b.readInt16BE(head + 36)), sc1000(b.readInt16BE(head + 38)), sc1000(b.readInt16BE(head + 40)), sc1000(b.readInt16BE(head + 42))], asc: sc1000(asc), desc: sc1000(desc), cap: sc1000(cap), numGlyphs, used: new Map() };
}
function cargaFuentes(dir) {
  const f = (n) => (existsSync(join(dir, n)) ? ttf(join(dir, n)) : null);
  const reg = f('PlusJakartaSans-Regular.ttf'), bold = f('PlusJakartaSans-Bold.ttf'), disp = f('Sora-ExtraBold.ttf');
  const std = (bold) => ({ kind: 'std', bold });
  return { reg: reg || std(false), bold: bold || std(true), disp: disp || bold || std(true) };
}
const medida = (font, s, size) => {
  if (font.kind === 'std') return [...s].reduce((a, c) => a + (/[0-9]/.test(c) ? 556 : ((font.bold ? bd : rg)[base(c)] ?? 556)) * size / 1000, 0);
  return [...s].reduce((a, c) => a + (font.adv(font.gid(c.codePointAt(0))) * size) / font.upm, 0);
};

/* ---------- Imagenes: PNG (cualquier tipo de 8 bits o paleta) y JPEG, aplanadas sobre blanco ---------- */
const DICT_PNG = (w) => `/Filter /FlateDecode /DecodeParms << /Predictor 15 /Colors 3 /BitsPerComponent 8 /Columns ${w} >>`;
function png(file) {   // recursos propios de assets/pdf (RGB 8 bits): se incrustan sin recomprimir
  const b = readFileSync(join(ROOT, 'assets/pdf', file));
  let p = 8, idat = [], w, h;
  while (p < b.length) {
    const len = b.readUInt32BE(p), type = b.toString('latin1', p + 4, p + 8), d = b.subarray(p + 8, p + 8 + len);
    if (type === 'IHDR') { w = d.readUInt32BE(0); h = d.readUInt32BE(4); if (d[8] !== 8 || d[9] !== 2 || d[12] !== 0) throw new Error(file + ': se requiere PNG RGB de 8 bits sin entrelazar'); }
    if (type === 'IDAT') idat.push(d);
    p += 12 + len;
  }
  return { w, h, data: Buffer.concat(idat), dict: `/ColorSpace /DeviceRGB /BitsPerComponent 8 ${DICT_PNG(w)}` };
}
export function decodePng(b) {
  if (b.length < 33 || b.toString('latin1', 1, 4) !== 'PNG') throw new Error('No es un PNG');
  let p = 8, w, h, depth, ct, il, plte = null, trns = null; const idat = [];
  while (p + 8 <= b.length) {
    const len = b.readUInt32BE(p), type = b.toString('latin1', p + 4, p + 8), d = b.subarray(p + 8, p + 8 + len);
    if (type === 'IHDR') { w = d.readUInt32BE(0); h = d.readUInt32BE(4); depth = d[8]; ct = d[9]; il = d[12]; }
    else if (type === 'PLTE') plte = d; else if (type === 'tRNS') trns = d; else if (type === 'IDAT') idat.push(d); else if (type === 'IEND') break;
    p += 12 + len;
  }
  if (!w || !h || w > 4000 || h > 4000) throw new Error('Dimensiones de imagen no validas');
  if (il) throw new Error('PNG entrelazado no soportado');
  const canales = { 0: 1, 2: 3, 3: 1, 4: 2, 6: 4 }[ct]; if (!canales) throw new Error('Tipo de PNG no soportado');
  if (![1, 2, 4, 8, 16].includes(depth) || (depth < 8 && ct !== 3 && ct !== 0) || (depth === 16 && ct === 3)) throw new Error('Profundidad de PNG no soportada');
  const bits = canales * depth, bpp = Math.max(1, bits >> 3), fila = Math.ceil((w * bits) / 8);
  const raw = inflateSync(Buffer.concat(idat)); if (raw.length < (fila + 1) * h) throw new Error('PNG incompleto');
  const out = Buffer.alloc(fila * h);
  for (let y = 0; y < h; y++) {
    const f = raw[y * (fila + 1)], s = y * (fila + 1) + 1, o = y * fila;
    for (let x = 0; x < fila; x++) {
      const a = x >= bpp ? out[o + x - bpp] : 0, up = y ? out[o - fila + x] : 0, c = y && x >= bpp ? out[o - fila + x - bpp] : 0, v = raw[s + x];
      let r;
      if (f === 0) r = v; else if (f === 1) r = v + a; else if (f === 2) r = v + up; else if (f === 3) r = v + ((a + up) >> 1);
      else if (f === 4) { const pp = a + up - c, pa = Math.abs(pp - a), pb = Math.abs(pp - up), pc = Math.abs(pp - c); r = v + (pa <= pb && pa <= pc ? a : pb <= pc ? up : c); }
      else throw new Error('Filtro PNG no valido');
      out[o + x] = r & 255;
    }
  }
  const rgb = Buffer.alloc(w * h * 3), mezcla = (v, a) => Math.round((v * a + 255 * (255 - a)) / 255);
  const muestra = (y, x, k) => { // valor de 0..255 del canal k del pixel (x,y)
    if (depth === 8) return out[y * fila + x * canales + k];
    if (depth === 16) return out[y * fila + (x * canales + k) * 2];
    const pos = x * depth, byte = out[y * fila + (pos >> 3)], sh = 8 - depth - (pos & 7); return (byte >> sh) & ((1 << depth) - 1);
  };
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    let r, g, bl, a = 255; const i = (y * w + x) * 3;
    if (ct === 2) { r = muestra(y, x, 0); g = muestra(y, x, 1); bl = muestra(y, x, 2); }
    else if (ct === 6) { r = muestra(y, x, 0); g = muestra(y, x, 1); bl = muestra(y, x, 2); a = muestra(y, x, 3); }
    else if (ct === 0 || ct === 4) { let v = muestra(y, x, 0); if (depth < 8) v = Math.round((v * 255) / ((1 << depth) - 1)); r = g = bl = v; if (ct === 4) a = muestra(y, x, 1); }
    else { const idx = muestra(y, x, 0); if (!plte || idx * 3 + 2 >= plte.length) throw new Error('Paleta PNG no valida'); r = plte[idx * 3]; g = plte[idx * 3 + 1]; bl = plte[idx * 3 + 2]; if (trns && idx < trns.length) a = trns[idx]; }
    rgb[i] = mezcla(r, a); rgb[i + 1] = mezcla(g, a); rgb[i + 2] = mezcla(bl, a);
  }
  return { w, h, rgb };
}
export function cargaImagen(b) {   // PNG o JPEG (Buffer) -> imagen lista para el PDF
  if (b[0] === 0x89 && b.toString('latin1', 1, 4) === 'PNG') { const { w, h, rgb } = decodePng(b); return { w, h, data: deflateSync(rgb), dict: '/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode' }; }
  if (b[0] === 0xff && b[1] === 0xd8) {
    let p = 2;
    while (p + 9 < b.length) {
      if (b[p] !== 0xff) { p++; continue; }
      const m = b[p + 1];
      if (m >= 0xc0 && m <= 0xcf && ![0xc4, 0xc8, 0xcc].includes(m)) {
        const h = b.readUInt16BE(p + 5), w = b.readUInt16BE(p + 7), n = b[p + 9];
        if (n === 4) throw new Error('JPEG CMYK no soportado: usa PNG o JPEG RGB');
        if (!w || !h || w > 4000 || h > 4000) throw new Error('Dimensiones de imagen no validas');
        return { w, h, data: b, dict: `/ColorSpace ${n === 1 ? '/DeviceGray' : '/DeviceRGB'} /BitsPerComponent 8 /Filter /DCTDecode` };
      }
      p += 2 + b.readUInt16BE(p + 2);
    }
    throw new Error('JPEG no valido');
  }
  throw new Error('Formato de imagen no soportado (usa PNG o JPEG)');
}
const aBuffer = (x) => (Buffer.isBuffer(x) ? x : readFileSync(x));

const MESES = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
export function fechaLarga(iso) { const [y, m, d] = iso.split('-').map(Number); return `${d} de ${MESES[m - 1]} de ${y}`; }
const num = (n) => String(n).replace('.', ',');

function lineas(font, texto, size, max) {
  const out = []; let l = '';
  for (const w of texto.split(' ')) { const t = l ? l + ' ' + w : w; if (medida(font, t, size) > max && l) { out.push(l); l = w; } else l = t; }
  return [...out, l];
}
// Reduce el cuerpo hasta que el texto cabe en `maxLineas` lineas del ancho dado
function ajusta(font, texto, max, maxSize, minSize, maxLineas) {
  for (let s = maxSize; s >= minSize; s -= 1) { const l = lineas(font, texto, s, max); if (l.length <= maxLineas) return { size: s, lineas: l }; }
  return { size: minSize, lineas: lineas(font, texto, minSize, max).slice(0, maxLineas) };
}

// Operaciones de dibujo de una pagina: rectangulos, lineas, texto (fuente estandar o TTF incrustada) e imagenes.
function lienzo(fontsUsed) {
  const nombresF = new Map(fontsUsed.map(([n, f]) => [f, n]));
  const o = [];
  const rect = (x, y, w, h, c, mode = 'f', lw = 1) => o.push(`q ${c.join(' ')} ${mode === 'f' ? 'rg' : 'RG'} ${lw} w ${x} ${y} ${w} ${h} re ${mode} Q`);
  const linea = (x1, y1, x2, y2, c, lw) => o.push(`q ${c.join(' ')} RG ${lw} w ${x1} ${y1} m ${x2} ${y2} l S Q`);
  const texto = (s, x, y, size, c, font, centrado = false, derecha = false) => {
    const w = medida(font, s, size), xx = centrado ? x - w / 2 : derecha ? x - w : x, nf = nombresF.get(font);
    let show;
    if (font.kind === 'std') show = `(${esc(s)}) Tj`;
    else {
      let hex = '';
      for (const ch of s) { const cp = ch.codePointAt(0), g = font.gid(cp); font.used.set(g, cp); hex += g.toString(16).padStart(4, '0'); }
      show = `<${hex}> Tj`;
    }
    o.push(`BT ${c.join(' ')} rg /${nf} ${size} Tf ${xx.toFixed(2)} ${y} Td ${show} ET`);
    return w;
  };
  const img = (n, w, h, x, y) => o.push(`q ${w} 0 0 ${h} ${x} ${y} cm /${n} Do Q`);
  return { o, rect, linea, texto, img };
}

export function certificadoPdf({ nombre, curso, horas, fecha, codigo, nota, minimo, modalidad, cisco = false, muestra = false, firma = true, entidad = null, fontDir = process.env.PLACETAEDU_FONT_DIR || join(ROOT, 'assets/fonts') }) {
  const F = cargaFuentes(fontDir);
  const firmaFile = join(ROOT, 'assets/pdf/firma.png');
  const logoEnt = entidad && entidad.logo ? cargaImagen(aBuffer(entidad.logo)) : null;
  const imgs = [['Im1', png('logo.png')], ['Im2', png('seal.png')], ...(cisco ? [['Im3', png('cisco.png')]] : []),
    ...(firma && existsSync(firmaFile) ? [['Im4', png('firma.png')]] : []), ...(logoEnt ? [['Im5', logoEnt]] : [])];
  const fontsUsed = [['F1', F.reg], ['F2', F.bold], ['F3', F.disp]];
  const { o, rect, linea, texto, img } = lienzo(fontsUsed);
  const MX = 56, MAXW = W - 2 * MX;

  rect(5, 5, W - 10, H - 10, INK, 'S', 10);
  rect(22, 22, W - 44, H - 44, PERI, 'S', 1.5);
  img('Im1', 190, 57, MX, H - 48 - 57);
  img('Im2', 78, 80, W - MX - 78, H - 44 - 80);
  if (logoEnt) { const k = Math.min(190 / logoEnt.w, 46 / logoEnt.h), lw = logoEnt.w * k, lh = logoEnt.h * k; img('Im5', lw.toFixed(1), lh.toFixed(1), (W / 2 - lw / 2).toFixed(1), (H - 48 - 46 + (46 - lh) / 2).toFixed(1)); }
  texto('CERTIFICADO DE APROVECHAMIENTO', W / 2, 420, 26, INK, F.disp, true);
  texto('PlacetaEDU, el campus del Departamento de Educación de Grupo de La Placeta, certifica que', W / 2, 391, 12, GRIS, F.reg, true);
  const n = ajusta(F.disp, nombre, MAXW - 40, 34, 20, 1);
  texto(n.lineas[0], W / 2, 343, n.size, INK, F.disp, true);
  const nw = Math.min(medida(F.disp, n.lineas[0], n.size) + 60, MAXW);
  linea(W / 2 - nw / 2, 333, W / 2 + nw / 2, 333, PERI, 2);
  texto('ha superado con aprovechamiento el curso', W / 2, 304, 13, GRIS, F.reg, true);
  const c = ajusta(F.disp, curso, 640, 24, 15, 2);
  let y = 274;
  for (const l of c.lineas) { texto(l, W / 2, y, c.size, INK, F.disp, true); y -= c.size + 6; }
  const det = [modalidad, `${horas} horas`, nota != null ? `calificación final: ${num(nota)} sobre 100${minimo != null ? ` (nota mínima: ${num(minimo)})` : ''}` : null].filter(Boolean).join('  ·  ');
  const d = ajusta(F.reg, det, MAXW - 20, 12, 8, 1);
  texto(d.lineas[0], W / 2, y - 8, d.size, GRIS, F.reg, true);
  if (entidad && entidad.nombre) { const e = ajusta(F.reg, `Realizado en colaboración con ${entidad.nombre}`, MAXW - 20, 11, 8, 1); texto(e.lineas[0], W / 2, y - 26, e.size, GRIS, F.reg, true); }
  if (cisco) {
    img('Im3', 104, 26, MX, 116);
    const t = lineas(F.reg, 'Curso preparado con Cisco Networking Academy. El certificado de Cisco, si procede, lo expide Cisco bajo sus propias condiciones.', 8, 190);
    t.forEach((l, i) => texto(l, MX + 114, 134 - i * 10, 8, GRIS, F.reg));
  }
  const cx = W / 2;
  if (firma && existsSync(firmaFile)) img('Im4', 74, 70, cx - 37, 101);
  linea(cx - 120, 104, cx + 120, 104, INK, 1);
  texto('Mikel Alegre Marcos', cx, 90, 11, INK, F.bold, true);
  texto('Presidente de Grupo de La Placeta', cx, 77, 9.5, GRIS, F.reg, true);
  const rx = W - MX;
  texto('Expedido el', rx, 132, 9, GRIS, F.reg, false, true);
  texto(fechaLarga(fecha), rx, 118, 11.5, INK, F.bold, false, true);
  texto('Código de verificación', rx, 96, 9, GRIS, F.reg, false, true);
  texto(codigo, rx, 82, 11.5, INK, F.bold, false, true);
  texto('Puedes comprobar la autenticidad de este certificado en PlacetaEDU con su código de verificación.', W / 2, 42, 8, GRIS, F.reg, true);
  if (muestra) texto('MUESTRA SIN VALIDEZ · datos ficticios', W / 2, 54, 9, ROJO, F.bold, true);

  return ensamblaPdf({ o, imgs, fontsUsed, w: W, h: H, titulo: 'Certificado · ' + curso });
}

// Une contenido, fuentes (subconjuntos TTF o Helvetica) e imagenes en un PDF 1.4 de una pagina con su tabla xref.
function ensamblaPdf({ o, imgs, fontsUsed, w, h, titulo }) {
  const content = Buffer.from(o.join('\n'), 'latin1');
  const objs = [];
  const add = (b) => { objs.push(Buffer.isBuffer(b) ? b : Buffer.from(b, 'latin1')); return objs.length; };
  const stream = (dict, data) => Buffer.concat([Buffer.from(`<< ${dict} /Length ${data.length} >>\nstream\n`, 'latin1'), data, Buffer.from('\nendstream')]);
  add('<< /Type /Catalog /Pages 2 0 R >>');
  add('<< /Type /Pages /Kids [3 0 R] /Count 1 >>');
  const pageIdx = add('');                 // se rellena al final (necesita referencias a fuentes e imagenes)
  const contentIdx = add(stream('', content));
  const fontRefs = [];
  const seen = new Map();
  for (const [name, f] of fontsUsed) {
    if (seen.has(f)) { fontRefs.push(`/${name} ${seen.get(f)} 0 R`); continue; }
    let ref;
    if (f.kind === 'std') ref = add(`<< /Type /Font /Subtype /Type1 /BaseFont /${f.bold ? 'Helvetica-Bold' : 'Helvetica'} /Encoding /WinAnsiEncoding >>`);
    else {
      const gids = [...f.used.keys()].sort((a, b) => a - b);
      const ff = add(stream(`/Filter /FlateDecode /Length1 ${f.data.length}`, deflateSync(f.data)));
      const fd = add(`<< /Type /FontDescriptor /FontName /${f.name} /Flags 4 /FontBBox [${f.bbox.join(' ')}] /ItalicAngle 0 /Ascent ${f.asc} /Descent ${f.desc} /CapHeight ${f.cap} /StemV 80 /FontFile2 ${ff} 0 R >>`);
      const w = gids.map((g) => `${g} [${Math.round((f.adv(g) * 1000) / f.upm)}]`).join(' ');
      const cid = add(`<< /Type /Font /Subtype /CIDFontType2 /BaseFont /${f.name} /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor ${fd} 0 R /DW 1000 /W [${w}] /CIDToGIDMap /Identity >>`);
      const map = gids.map((g) => `<${g.toString(16).padStart(4, '0')}> <${f.used.get(g).toString(16).padStart(4, '0')}>`);
      const cmap = `/CIDInit /ProcSet findresource begin 12 dict begin begincmap /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def /CMapName /Adobe-Identity-UCS def /CMapType 2 def 1 begincodespacerange <0000> <FFFF> endcodespacerange ${map.length} beginbfchar ${map.join(' ')} endbfchar endcmap CMapName currentdict /CMap defineresource pop end end`;
      const tu = add(stream('', Buffer.from(cmap, 'latin1')));
      ref = add(`<< /Type /Font /Subtype /Type0 /BaseFont /${f.name} /Encoding /Identity-H /DescendantFonts [${cid} 0 R] /ToUnicode ${tu} 0 R >>`);
    }
    seen.set(f, ref); fontRefs.push(`/${name} ${ref} 0 R`);
  }
  const xo = imgs.map(([nm, im]) => `/${nm} ${add(stream(`/Type /XObject /Subtype /Image /Width ${im.w} /Height ${im.h} ${im.dict}`, im.data))} 0 R`).join(' ');
  objs[pageIdx - 1] = Buffer.from(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${w} ${h}] /Resources << /Font << ${fontRefs.join(' ')} >> /XObject << ${xo} >> >> /Contents ${contentIdx} 0 R >>`, 'latin1');
  const info = add(`<< /Title (${esc(titulo)}) /Author (PlacetaEDU · Grupo de La Placeta) /Producer (PlacetaEDU) >>`);

  const parts = [Buffer.from('%PDF-1.4\n%\xE2\xE3\xCF\xD3\n', 'latin1')], offs = [];
  let pos = parts[0].length;
  objs.forEach((b, i) => { offs.push(pos); const s = Buffer.concat([Buffer.from(`${i + 1} 0 obj\n`), b, Buffer.from('\nendobj\n')]); parts.push(s); pos += s.length; });
  let xref = `xref\n0 ${objs.length + 1}\n0000000000 65535 f \n` + offs.map((x) => String(x).padStart(10, '0') + ' 00000 n \n').join('');
  xref += `trailer\n<< /Size ${objs.length + 1} /Root 1 0 R /Info ${info} 0 R >>\nstartxref\n${pos}\n%%EOF\n`;
  parts.push(Buffer.from(xref));
  return Buffer.concat(parts);
}

// Documento de alta de la cuenta temporal de Office (A4 vertical). Lleva la contrasena inicial: se envia y no se guarda.
export function dotacionOfficePdf({ nombre, curso, upn, password, fecha, finCurso = null, urlOffice = 'https://www.office.com', muestra = false, fontDir = process.env.PLACETAEDU_FONT_DIR || join(ROOT, 'assets/fonts') }) {
  const F = cargaFuentes(fontDir), PW = 595, PH = 842, X = 56, MAX = PW - 2 * X;
  const imgs = [['Im1', png('logo.png')]], fontsUsed = [['F1', F.reg], ['F2', F.bold], ['F3', F.disp]];
  const { o, rect, texto, img } = lienzo(fontsUsed);
  let y;
  const parrafo = (s, { size = 10.5, c = GRIS, font = F.reg, gap = 6, sangria = 0 } = {}) => {
    for (const l of lineas(font, s, size, MAX - sangria)) { texto(l, X + sangria, y, size, c, font); y -= size * 1.45; }
    y -= gap;
  };

  rect(0, PH - 8, PW, 8, INK);
  img('Im1', 160, 48, X, PH - 96);
  y = PH - 140;
  texto('Cuenta temporal de Microsoft 365', X, y, 20, INK, F.disp); y -= 22;
  texto('Aplicaciones web de Office para las prácticas del curso', X, y, 11, GRIS, F.reg); y -= 32;
  parrafo(`Hola, ${nombre}. Para el curso «${curso}» se te ha creado una cuenta temporal con acceso a las aplicaciones web de Office (Word, Excel, PowerPoint y otras).`);
  y -= 4;
  rect(X, y - 78, MAX, 92, [0.93, 0.94, 1]);
  const dato = (etq, valor, dy, size = 11) => { texto(etq, X + 16, y - dy, 9, GRIS, F.reg); texto(valor, X + 150, y - dy, size, INK, F.bold); };
  dato('Dirección de acceso', urlOffice, 6); dato('Usuario', upn, 30); dato('Contraseña inicial', password, 54, 13);
  y -= 100;
  parrafo('Al entrar por primera vez tendrás que cambiar la contraseña. No la compartas con nadie y guarda este documento en un lugar seguro o bórralo cuando ya no lo necesites.');
  parrafo('Si Microsoft te pide configurar la verificación en dos pasos (aplicación Microsoft Authenticator o tu teléfono), puedes posponerla 14 días con «Omitir por ahora» o configurarla en ese momento.');
  texto('La cuenta es temporal: descarga tu trabajo', X, y, 13, ROJO, F.bold); y -= 22;
  parrafo('La cuenta y todo su contenido se eliminan automáticamente cuando terminas el curso o se emite tu certificado' + (finCurso ? `, y como muy tarde al cierre del curso (${fechaLarga(finCurso)})` : '') + '. Después no se pueden recuperar los archivos.', { c: INK, font: F.bold });
  parrafo('Antes de esa fecha, descarga en tu equipo (Archivo > Guardar como > Descargar una copia) todos los trabajos que quieras conservar.');
  texto('Condiciones de uso', X, y, 13, INK, F.bold); y -= 22;
  for (const l of [
    'Solo para las actividades del curso. Una cuenta por estudiante.',
    'Sin correo electrónico ni Teams, y sin acceso a recursos internos de Grupo de La Placeta.',
    'OneDrive de 100 MB y solo personal: no se pueden compartir archivos.',
    'La cuenta pertenece a PlacetaEDU y puede desactivarse si se usa para otros fines.',
    'Si tienes problemas para entrar, escríbenos desde el centro de ayuda de PlacetaEDU.'
  ]) { texto('·', X + 2, y, 10.5, GRIS, F.bold); parrafo(l, { gap: 2, sangria: 14 }); }
  texto(`Emitido el ${fechaLarga(fecha)} · PlacetaEDU · Departamento de Educación · Grupo de La Placeta`, X, 50, 8, GRIS, F.reg);
  if (muestra) texto('MUESTRA SIN VALIDEZ · datos ficticios', X, 66, 9, ROJO, F.bold);
  return ensamblaPdf({ o, imgs, fontsUsed, w: PW, h: PH, titulo: 'Cuenta temporal de Office · ' + curso });
}
