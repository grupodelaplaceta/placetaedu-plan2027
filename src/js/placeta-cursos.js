/* <placeta-cursos>: muestra los cursos de PlacetaEDU en cualquier web. Sin dependencias.
   Atributos opcionales: programa="placeta-joven|administracion", limit="6", titulo-nivel="2", api="https://dominio-de-placetaedu".
   Solo lee la API publica (GET). Todo el texto se inserta con textContent. */
const BASE = new URL(import.meta.url).origin;
const CSS = `
:host{display:block;font:500 16px/1.5 Sora,"Plus Jakarta Sans",system-ui,sans-serif;color:#1b0a5e}
*{box-sizing:border-box}
.tabs{display:flex;flex-wrap:wrap;gap:8px;margin:0 0 20px}
.tab{border:0;border-radius:999px;background:#e4e6ff;color:#1b0a5e;font:inherit;font-weight:700;font-size:.9rem;padding:9px 16px;cursor:pointer}
.tab[aria-pressed=true]{background:#1b0a5e;color:#fff}
.tab small{opacity:.7;font-weight:600;margin-left:4px}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(250px,1fr));gap:16px;margin:0;padding:0;list-style:none}
.card{display:flex;flex-direction:column;background:#f1f0ff;border-radius:24px;overflow:hidden;height:100%}
.card img{display:block;width:100%;height:auto;aspect-ratio:8/5;background:#d3d6ff}
.body{display:flex;flex-direction:column;gap:8px;padding:16px 18px 20px;flex:1}
.tags{display:flex;flex-wrap:wrap;gap:6px}
.tag{font-size:.74rem;font-weight:800;border-radius:999px;padding:3px 10px;background:#1b0a5e;color:#fff}
.tag.acc{background:#fff;color:#1b0a5e}
.tag.pj{background:#6c75ff}
h2,h3,h4{margin:0;font-size:1.15rem;line-height:1.2}
p{margin:0;font-size:.92rem;color:#55517a}
.meta{margin-top:auto;font-size:.85rem;font-weight:700}
a.btn{align-self:flex-start;background:#1b0a5e;color:#fff;border-radius:999px;padding:9px 18px;font-weight:700;font-size:.9rem;text-decoration:none}
a.btn:hover,.tab:hover{background:#4a52e0;color:#fff}
a:focus-visible,.tab:focus-visible{outline:3px solid #6c75ff;outline-offset:2px}
.msg{padding:24px;background:#f1f0ff;border-radius:24px;font-weight:600}
@media (prefers-reduced-motion:no-preference){.card{transition:transform .2s}.card:hover{transform:translateY(-4px)}}
`;
const sheet = typeof CSSStyleSheet === 'function' && 'replaceSync' in CSSStyleSheet.prototype ? new CSSStyleSheet() : null;
if (sheet) sheet.replaceSync(CSS);

const el = (tag, props = {}, ...kids) => {
  const n = document.createElement(tag);
  for (const [k, v] of Object.entries(props)) n[k] = v;
  for (const k of kids) n.append(k);
  return n;
};
// Solo se aceptan enlaces http(s) del mismo origen que la API.
const segura = (ruta, api) => { try { const u = new URL(ruta, api); return u.origin === new URL(api).origin && /^https?:$/.test(u.protocol) ? u.href : null; } catch { return null; } };

class PlacetaCursos extends HTMLElement {
  connectedCallback() {
    if (this._ok) return;
    this._ok = true;
    this.root = this.attachShadow({ mode: 'open' });
    if (sheet) this.root.adoptedStyleSheets = [sheet]; else this.root.append(el('style', { textContent: CSS }));
    this.api = (this.getAttribute('api') || BASE).replace(/\/+$/, '');
    this.programa = this.getAttribute('programa') || '';
    this.limit = Math.max(1, Math.min(50, parseInt(this.getAttribute('limit') || '12', 10) || 12));
    this.nivel = Math.max(2, Math.min(5, parseInt(this.getAttribute('titulo-nivel') || '3', 10) || 3));
    this.filtro = this.programa;
    this.cargar();
  }
  async cargar() {
    this.mostrar(el('p', { className: 'msg', textContent: 'Cargando cursos…' }));
    this.ctl = new AbortController();
    try {
      const r = await fetch(`${this.api}/api/v1/cursos.json`, { headers: { Accept: 'application/json' }, signal: this.ctl.signal });
      if (!r.ok) throw new Error(r.status);
      this.datos = await r.json();
      this.pintar();
    } catch (e) {
      if (e.name !== 'AbortError') this.mostrar(el('p', { className: 'msg', role: 'status', textContent: 'No se han podido cargar los cursos ahora mismo. Inténtalo de nuevo más tarde.' }));
    }
  }
  disconnectedCallback() { if (this.ctl) this.ctl.abort(); this._ok = false; }
  mostrar(...n) { [...this.root.children].filter((c) => c.tagName !== 'STYLE').forEach((c) => c.remove()); this.root.append(...n); }
  pintar() {
    const { cursos, programas } = this.datos;
    const out = [];
    if (!this.programa) {
      const tabs = el('div', { className: 'tabs', role: 'group' });
      tabs.setAttribute('aria-label', 'Filtrar cursos por modalidad');
      for (const [id, nombre, n] of [['', 'Todos', cursos.length], ...programas.filter((p) => p.total > 0).map((p) => [p.id, p.nombre, p.total])]) {
        const b = el('button', { type: 'button', className: 'tab' }, nombre, el('small', { textContent: `(${n})` }));
        b.setAttribute('aria-pressed', String(this.filtro === id));
        b.onclick = () => { this.filtro = id; this.pintar(); };
        tabs.append(b);
      }
      out.push(tabs);
    }
    const lista = cursos.filter((c) => !this.filtro || c.programa.id === this.filtro).slice(0, this.limit);
    if (!lista.length) { this.mostrar(...out, el('p', { className: 'msg', textContent: 'Todavía no hay cursos en esta modalidad.' })); return; }
    const ul = el('ul', { className: 'grid' });
    for (const c of lista) {
      const img = el('img', { src: segura(c.portada.url, this.api) || '', alt: c.portada.alt, loading: 'lazy', decoding: 'async' });
      img.width = c.portada.ancho; img.height = c.portada.alto;
      const href = segura(c.enlace, this.api);
      const cuerpo = el('div', { className: 'body' },
        el('div', { className: 'tags' }, el('span', { className: 'tag' + (c.programa.id === 'placeta-joven' ? ' pj' : ''), textContent: c.programa.nombre }), el('span', { className: 'tag acc', textContent: c.acceso.etiqueta })),
        el('h' + this.nivel, { textContent: c.titulo }), el('p', { textContent: c.resumen }), el('p', { className: 'meta', textContent: `${c.horas} h orientativas` }));
      if (href) cuerpo.append(el('a', { className: 'btn', href, rel: 'noopener', textContent: 'Ver el curso' }));
      ul.append(el('li', {}, el('article', { className: 'card' }, img, cuerpo)));
    }
    this.mostrar(...out, ul);
  }
}
if (!customElements.get('placeta-cursos')) customElements.define('placeta-cursos', PlacetaCursos);
