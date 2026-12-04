// Pinta los bloques de contenido de una unidad. Todo el DOM se construye con textContent (DEVAI Art. 12): nunca HTML.
const NS = 'http://www.w3.org/2000/svg';
function h(tag, cls, txt) { const e = document.createElement(tag); if (cls) e.className = cls; if (txt != null) e.textContent = txt; return e; }
function s(tag, attrs = {}, txt) { const e = document.createElementNS(NS, tag); for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, String(v)); if (txt != null) e.textContent = txt; return e; }
// Contexto de la persona: algunos bloques solo se muestran con PlacetaID vinculado (las condiciones de PostBeca).
let contexto = { placetaid: false };
export const contextoBloques = (c) => { contexto = { ...contexto, ...c }; };
const corta = (t, n) => (t.length > n ? `${t.slice(0, Math.max(n - 1, 1))}…` : t);

function diagrama(d) {
  const fig = h('figure', 'diagrama'), n = d.nodos.length;
  if (d.tipo === 'flujo') {
    const ol = h('ol', 'flujo');
    d.nodos.forEach((t) => ol.append(h('li', null, t)));
    fig.append(ol);
  } else {
    const svg = s('svg', { viewBox: '0 0 600 300', role: 'img', 'aria-label': d.alt, class: 'fig-svg' }), caja = (x, y, w, t, centro) => {
      const g = s('g'); g.append(s('rect', { x: x - w / 2, y: y - 17, width: w, height: 34, rx: 10, class: centro ? 'nodo centro' : 'nodo' }), s('text', { x, y: y + 5, 'text-anchor': 'middle', class: 'nt' }, corta(t, Math.floor((w - 10) / 7))));
      return g;
    }, linea = (x1, y1, x2, y2) => s('line', { x1, y1, x2, y2, class: 'enlace' });
    const lineas = [], cajas = [];
    if (d.tipo === 'estrella') {
      const [centro, ...r] = d.nodos;
      r.forEach((t, i) => { const a = (2 * Math.PI * i) / r.length - Math.PI / 2, x = 300 + 215 * Math.cos(a), y = 150 + 105 * Math.sin(a); lineas.push(linea(300, 150, x, y)); cajas.push(caja(x, y, 120, t)); });
      cajas.push(caja(300, 150, 130, centro, true));
    } else if (d.tipo === 'anillo') {
      const p = d.nodos.map((t, i) => { const a = (2 * Math.PI * i) / n - Math.PI / 2; return [300 + 215 * Math.cos(a), 150 + 105 * Math.sin(a), t]; });
      p.forEach(([x, y, t], i) => { const [x2, y2] = p[(i + 1) % n]; lineas.push(linea(x, y, x2, y2)); cajas.push(caja(x, y, 120, t)); });
    } else if (d.tipo === 'bus') {
      lineas.push(s('line', { x1: 30, y1: 150, x2: 570, y2: 150, class: 'enlace grueso' }));
      d.nodos.forEach((t, i) => { const x = 60 + (480 * i) / Math.max(n - 1, 1), y = i % 2 ? 235 : 65; lineas.push(linea(x, y, x, 150)); cajas.push(caja(Math.min(Math.max(x, 70), 530), y, 120, t)); });
    } else {   // jerarquia
      const [raiz, ...hijos] = d.nodos, w = Math.min(120, 580 / hijos.length - 8);
      hijos.forEach((t, i) => { const x = 300 + (i - (hijos.length - 1) / 2) * (w + 8); lineas.push(linea(300, 60, x, 220)); cajas.push(caja(x, 220, w, t)); });
      cajas.push(caja(300, 60, 140, raiz, true));
    }
    svg.append(...lineas, ...cajas); fig.append(svg);
  }
  fig.append(h('figcaption', null, `${d.titulo}. ${d.tipo === 'flujo' ? '' : d.nodos.join(' · ')}`.trim()));
  return fig;
}

export function pintaBloque(b) {
  if (b.placetaid) {   // { placetaid: { si: [bloques], no: [bloques] } }
    const c = h('div', 'bloques-pz');
    for (const x of (contexto.placetaid ? b.placetaid.si : b.placetaid.no) || []) c.append(pintaBloque(x));
    return c;
  }
  if (b.h) return h('h4', null, b.h);
  if (b.p) return h('p', null, b.p);
  if (b.aviso) return h('p', 'aviso', b.aviso);
  if (b.ul || b.ol) { const l = h(b.ul ? 'ul' : 'ol'); for (const t of b.ul || b.ol) l.append(h('li', null, t)); return l; }
  if (b.codigo) { const pre = h('pre', 'codigo'), c = h('code', null, b.codigo.texto); pre.append(c); pre.setAttribute('aria-label', `Código ${b.codigo.lenguaje}`); return pre; }
  if (b.tabla) {
    const t = h('table', 't t-contenido'), cab = h('tr');
    for (const x of b.tabla.cabecera) { const th = h('th', null, x); th.scope = 'col'; cab.append(th); }
    t.append(cab);
    for (const f of b.tabla.filas) { const tr = h('tr'); for (const x of f) tr.append(h('td', null, x)); t.append(tr); }
    const w = h('div', 'tabla-wrap'); w.append(t); return w;
  }
  if (b.diagrama) return diagrama(b.diagrama);
  if (b.video) {
    const v = b.video, caja = h('div', 'video-bloque'), cabecera = h('div', 'video-ph');
    cabecera.append(h('b', null, v.titulo), h('span', 'mut', `Vídeo de unos ${v.duracion_min} min · pendiente de grabar`));
    const guion = h('details', 'transc'), tr = h('details', 'transc');
    guion.append(h('summary', null, 'Guion del vídeo'), h('p', null, v.guion)); tr.append(h('summary', null, 'Transcripción y subtítulos'), h('p', null, v.transcripcion));
    caja.append(cabecera, tr, guion); return caja;
  }
  if (b.laboratorio) {
    const l = b.laboratorio, c = h('div', 'lab');
    c.append(h('h4', null, 'Objetivo'), h('p', null, l.objetivo));
    if (l.materiales?.length) { c.append(h('h4', null, 'Materiales')); const u = h('ul'); l.materiales.forEach((t) => u.append(h('li', null, t))); c.append(u); }
    c.append(h('h4', null, 'Pasos')); const o = h('ol'); l.pasos.forEach((t) => o.append(h('li', null, t))); c.append(o);
    c.append(h('h4', null, 'Qué entregas'), h('p', null, l.entrega), h('h4', null, 'Cómo se califica')); const k = h('ul'); l.criterios.forEach((t) => k.append(h('li', null, t))); c.append(k);
    return c;
  }
  if (b.fuentes) {   // recursos externos: se enlazan (no se copian), con titulo, autor y destino visibles
    const u = h('ul', 'fuentes');
    for (const f of b.fuentes) {
      if (!/^https:\/\//.test(f.url || '')) continue;
      const li = h('li'), a = h('a', null, f.titulo);
      a.href = f.url; a.target = '_blank'; a.rel = 'noopener noreferrer external';
      li.append(a, h('span', 'mut', ` · ${f.autor}${f.nota ? ` · ${f.nota}` : ''}`));
      u.append(li);
    }
    return u;
  }
  if (b.descarga && /^\/descargas\/[\w.-]+$/.test(b.descarga.href || '')) {
    const a = h('a', 'btn sm descarga', b.descarga.texto);
    a.href = b.descarga.href; a.setAttribute('download', '');
    const c = h('p'); c.append(a); return c;
  }
  return h('span');
}
