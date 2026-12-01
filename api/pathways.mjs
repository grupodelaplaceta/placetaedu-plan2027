// API publica de solo lectura de PlacetaEDU para Placeta Joven (y otras webs del Grupo).
//   GET /pathways                      -> cursos exclusivos de Placeta Joven (por defecto)
//   GET /pathways?audience=public      -> catalogo publico
//   GET /pathways/{slug}               -> detalle de un curso
// Parametros: audience (placeta_joven|public), modality (open|convenio|cisco), limit (1-100), offset.
// Fuente: Supabase (RPC pathways_public, solo lectura con clave anon) o, si no esta configurado, src/data/courses.json.
// Variables: PUBLIC_SUPABASE_URL, PUBLIC_SUPABASE_ANON_KEY, PUBLIC_SITE_URL, ALLOWED_ORIGINS (coma), PLACETAJOVEN_API_KEY (opcional).
import { cabecerasPublicas } from './_lib/supabase.mjs';
import { createHash, timingSafeEqual } from 'node:crypto';
import fallback from '../src/data/courses.json' with { type: 'json' };

const AUDIENCES = new Set(['placeta_joven', 'public']);
const MODALITIES = new Set(['open', 'convenio', 'cisco']);
const LABEL = { open: 'Curso abierto', convenio: 'Curso por convenio', cisco: 'Curso Cisco Networking Academy' };
const SLUG = /^[a-z0-9-]{3,80}$/;
const json = (body, status, extra = {}) => new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json; charset=utf-8', 'X-Content-Type-Options': 'nosniff', ...extra } });
const error = (status, code, extra) => json({ error: code }, status, { 'Cache-Control': 'no-store', ...extra });

function corsHeaders(request, env) {
  const permitidos = (env.ALLOWED_ORIGINS || '').split(',').map((s) => s.trim()).filter(Boolean);
  const origin = request.headers.get('origin');
  const h = { Vary: 'Origin' };
  if (origin && permitidos.includes(origin)) {
    h['Access-Control-Allow-Origin'] = origin; h['Access-Control-Allow-Methods'] = 'GET, OPTIONS';
    h['Access-Control-Allow-Headers'] = 'Authorization, Content-Type'; h['Access-Control-Max-Age'] = '600';
  }
  return h;
}
function autorizado(request, env) {
  if (!env.PLACETAJOVEN_API_KEY) return true;
  const m = /^Bearer (.+)$/.exec(request.headers.get('authorization') || '');
  if (!m) return false;
  const a = Buffer.from(m[1]), b = Buffer.from(env.PLACETAJOVEN_API_KEY);
  return a.length === b.length && timingSafeEqual(a, b);
}
const unidades = (syl) => (syl || []).reduce((n, m) => n + (m.units || []).length, 0);
function normaliza(c, site, conFondo) {
  const syllabus = c.syllabus ?? (c.modules || []).map((m) => ({ title: m.title, units: m.units.map((u) => ({ title: u.title, kind: u.kind })) }));
  return {
    id: c.slug, slug: c.slug, title: c.title, summary: c.summary, description: c.description || '',
    modality: c.modality, modality_label: LABEL[c.modality], hours: c.hours, units: unidades(syllabus), level: c.level || 'Introductorio',
    audience: c.audience, postbeca: c.audience === 'placeta_joven' || conFondo.has(c.slug), objectives: c.objectives || [], passing_grade: Number(c.passing_grade ?? c.min ?? 50),
    progress_mode: c.progress_mode || c.progress || 'percent', certificate: true,
    cover: { tone: c.tone, glyph: c.glyph, url: `${site}/covers/${c.slug}.svg` }, syllabus,
    links: { self: `${site}/pathways/${c.slug}`, enroll: `${site}/acceder.html?programa=${encodeURIComponent(c.audience)}&curso=${encodeURIComponent(c.slug)}` }
  };
}
async function cargar(audience, env) {
  if (env.PUBLIC_SUPABASE_URL && env.PUBLIC_SUPABASE_ANON_KEY) {
    try {
      const r = await fetch(`${env.PUBLIC_SUPABASE_URL.replace(/\/$/, '')}/rest/v1/rpc/pathways_public`, {
        method: 'POST', signal: AbortSignal.timeout(5000),
        headers: cabecerasPublicas(env, { 'Content-Type': 'application/json' }),
        body: JSON.stringify({ aud: audience })
      });
      if (r.ok) return { rows: await r.json(), source: 'supabase' };
    } catch { /* se cae a los datos incluidos */ }
  }
  return { rows: fallback.filter((c) => c.audience === audience), source: 'static' };
}

// Cursos que dan PostBeca porque tienen fondo (tambien los que no son de Placeta Joven).
async function conPostbeca(env) {
  if (!env.PUBLIC_SUPABASE_URL || !env.PUBLIC_SUPABASE_ANON_KEY) return new Set();
  try {
    const r = await fetch(`${env.PUBLIC_SUPABASE_URL.replace(/\/$/, '')}/rest/v1/rpc/postbeca_courses`, {
      method: 'POST', signal: AbortSignal.timeout(5000), headers: cabecerasPublicas(env, { 'Content-Type': 'application/json' }), body: '{}' });
    return new Set(r.ok ? (await r.json()).map((x) => x.slug) : []);
  } catch { return new Set(); }
}

export async function handle(request, env = process.env) {
  const cors = corsHeaders(request, env);
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (request.method !== 'GET') return error(405, 'method_not_allowed', { ...cors, Allow: 'GET, OPTIONS' });
  if (!autorizado(request, env)) return error(401, 'unauthorized', { ...cors, 'WWW-Authenticate': 'Bearer' });
  const url = new URL(request.url), q = url.searchParams, site = (env.PUBLIC_SITE_URL || url.origin).replace(/\/$/, '');
  const audience = q.get('audience') ?? 'placeta_joven', modality = q.get('modality'), slug = q.get('slug');
  const limit = q.has('limit') ? Number(q.get('limit')) : 50, offset = q.has('offset') ? Number(q.get('offset')) : 0;
  if (!AUDIENCES.has(audience)) return error(400, 'invalid_audience', cors);
  if (modality && !MODALITIES.has(modality)) return error(400, 'invalid_modality', cors);
  if (slug && !SLUG.test(slug)) return error(400, 'invalid_slug', cors);
  if (!Number.isInteger(limit) || limit < 1 || limit > 100 || !Number.isInteger(offset) || offset < 0) return error(400, 'invalid_paging', cors);

  const [{ rows, source }, conFondo] = await Promise.all([cargar(audience, env), conPostbeca(env)]);
  let lista = rows.map((c) => normaliza(c, site, conFondo));
  if (modality) lista = lista.filter((c) => c.modality === modality);
  let cuerpo;
  if (slug) {
    const c = lista.find((x) => x.slug === slug);
    if (!c) return error(404, 'not_found', cors);
    cuerpo = { version: 1, source, pathway: c };
  } else {
    cuerpo = { version: 1, source, audience, total: lista.length, count: Math.min(limit, Math.max(0, lista.length - offset)), limit, offset, pathways: lista.slice(offset, offset + limit) };
  }
  const texto = JSON.stringify(cuerpo), etag = `"${createHash('sha1').update(texto).digest('hex').slice(0, 20)}"`;
  const h = { ...cors, ETag: etag, 'Cache-Control': 'public, s-maxage=300, stale-while-revalidate=600', 'X-Content-Type-Options': 'nosniff', 'Content-Type': 'application/json; charset=utf-8' };
  if (request.headers.get('if-none-match') === etag) return new Response(null, { status: 304, headers: h });
  return new Response(texto, { status: 200, headers: h });
}
export const GET = (request) => handle(request);
export const OPTIONS = (request) => handle(request);
