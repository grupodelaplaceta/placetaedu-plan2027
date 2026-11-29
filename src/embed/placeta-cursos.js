// Cursos de PlacetaEDU para otras webs del Grupo. Sin dependencias y sin HTML interpretado (solo textContent).
// Uso:  <script type="module" src="https://<dominio-edu>/embed/placeta-cursos.js"></script>
//       <placeta-cursos limit="6"></placeta-cursos>
// Atributos: api (origen de PlacetaEDU; por defecto, el de este archivo), audience, limit, titulo-nivel (2 a 6).
export function urlCursos(api, { audience = 'placeta_joven', limit } = {}) {
  const u = new URL('/pathways', api);
  u.searchParams.set('audience', audience === 'public' ? 'public' : 'placeta_joven');
  const n = Number(limit);
  if (Number.isInteger(n) && n >= 1 && n <= 100) u.searchParams.set('limit', String(n));
  return u.href;
}
// Solo se aceptan enlaces http(s) del propio PlacetaEDU.
export function enlaceSeguro(valor, api) {
  try { const u = new URL(valor); return /^https?:$/.test(u.protocol) && u.origin === new URL(api).origin ? u.href : null; } catch { return null; }
}
export async function pideCursos(api, opciones, fetchImpl = globalThis.fetch) {
  const r = await fetchImpl(urlCursos(api, opciones), { headers: { Accept: 'application/json' }, signal: AbortSignal.timeout(8000) });
  if (!r.ok) throw new Error('PlacetaEDU respondió ' + r.status);
  const j = await r.json();
  if (j?.version !== 1 || !Array.isArray(j.pathways)) throw new Error('Respuesta no reconocida');
  return j.pathways;
}

// Estilo minimo y adaptable: la web anfitriona puede cambiarlo con ::part() y las variables --placeta-*.
const ESTILO = `:host{display:block;color:var(--placeta-tinta,#1b0a5e);font:inherit}
ul{list-style:none;margin:0;padding:0;display:grid;grid-template-columns:repeat(auto-fill,minmax(240px,1fr));gap:18px}
li{display:flex;flex-direction:column;background:var(--placeta-fondo,#fff);border-radius:20px;overflow:hidden}
img{display:block;width:100%;height:auto;aspect-ratio:8/5}div{display:flex;flex-direction:column;gap:8px;padding:16px;flex:1}
h2,h3,h4,h5,h6{margin:0;font-size:1.1rem;line-height:1.2}p{margin:0;line-height:1.5}small{opacity:.8}
a{margin-top:auto;align-self:flex-start;background:var(--placeta-acento,#6c75ff);color:#120845;border-radius:12px;padding:9px 16px;font-weight:700;text-decoration:none}`;

if (globalThis.customElements && !customElements.get('placeta-cursos')) {
  customElements.define('placeta-cursos', class extends HTMLElement {
    connectedCallback() {
      if (this.shadowRoot) return;
      this.attachShadow({ mode: 'open' });
      this.carga();
    }
    async carga() {
      const el = (t, texto) => { const e = document.createElement(t); if (texto != null) e.textContent = texto; return e; };
      // Hoja construida desde JavaScript: funciona con CSP sin 'unsafe-inline'.
      const hoja = new CSSStyleSheet(); hoja.replaceSync(ESTILO); this.shadowRoot.adoptedStyleSheets = [hoja];
      const estado = el('p', 'Cargando cursos…'); estado.setAttribute('role', 'status'); this.shadowRoot.replaceChildren(estado);
      const api = this.getAttribute('api') || new URL(import.meta.url).origin;
      const n = Number(this.getAttribute('titulo-nivel')), titulo = 'h' + (n >= 2 && n <= 6 ? n : 3);
      try {
        const cursos = await pideCursos(api, { audience: this.getAttribute('audience') || undefined, limit: this.getAttribute('limit') });
        if (!cursos.length) { estado.textContent = 'Ahora mismo no hay cursos disponibles.'; return; }
        const lista = el('ul'); lista.setAttribute('part', 'lista');
        for (const c of cursos) {
          const li = el('li'); li.setAttribute('part', 'curso');
          const portada = enlaceSeguro(c.cover?.url, api);
          if (portada) { const i = el('img'); i.src = portada; i.alt = ''; i.width = 480; i.height = 300; i.loading = 'lazy'; li.append(i); }
          const caja = el('div'); caja.append(el(titulo, c.title), el('p', c.summary), el('small', `${c.modality_label} · ${c.hours} h · ${c.units} unidades`));
          const destino = enlaceSeguro(c.links?.enroll, api);
          if (destino) { const a = el('a', 'Ver el curso'); a.href = destino; a.setAttribute('part', 'enlace'); a.setAttribute('aria-label', 'Ver el curso ' + c.title); caja.append(a); }
          li.append(caja); lista.append(li);
        }
        this.shadowRoot.replaceChildren(lista);
      } catch {
        const b = el('button', 'Reintentar'); b.type = 'button'; b.addEventListener('click', () => this.carga());
        estado.textContent = 'No se han podido cargar los cursos.'; this.shadowRoot.append(b);
      }
    }
  });
}
