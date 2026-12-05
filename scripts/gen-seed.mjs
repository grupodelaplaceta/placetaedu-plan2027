// Genera supabase/seed.sql a partir de src/data/courses.json (los cursos de la plataforma, sin propietario).
// Estado al crearlos: retirado -> archivado; con convocatorias o interno -> borrador (convocatorias: es el curso base, se publican las convocatorias; interno: lo publica administracion tras revisarlo,
// ver gen-contenidos.mjs); el resto, publicado. Al volver a aplicar la semilla no se cambia el estado que haya puesto administracion.
import { readFileSync, writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const q = (s) => `'${String(s).replace(/'/g, "''")}'`;
const j = (o) => `${q(JSON.stringify(o))}::jsonb`;
export const estado = (c) => c.retirado ? 'archived' : c.convocatorias?.length || c.interno ? 'draft' : 'published';
export function seedSql(courses) {
  const filas = courses.map((c) => `(${[q(c.slug), q(c.title), q(c.summary), q(c.description), `${q(c.modality)}::public.course_modality`, `${q(estado(c))}::public.publish_status`, c.hours,
    `${q(c.audience)}::public.course_audience`, q(c.tone), q(c.glyph), j(c.objectives), j(c.modules), c.min, q(c.progress), c.tipo ? q(c.tipo) : 'null', c.postbeca ?? 'null'].join(', ')})`);
  return `-- Generado por scripts/gen-seed.mjs desde src/data/courses.json. No editar a mano.\n-- Cursos de la plataforma (sin propietario). Se aplica despues de las migraciones.\ninsert into public.courses\n  (slug, title, summary, description, modality, status, hours, audience, tone, glyph, objectives, syllabus, passing_grade, progress_mode, tipo, postbeca_prevista)\nvalues\n${filas.join(',\n')}\non conflict (slug) do update set\n  title = excluded.title, summary = excluded.summary, description = excluded.description, modality = excluded.modality, hours = excluded.hours,\n  audience = excluded.audience, tone = excluded.tone, glyph = excluded.glyph, objectives = excluded.objectives, syllabus = excluded.syllabus,\n  passing_grade = excluded.passing_grade, progress_mode = excluded.progress_mode,\n  tipo = coalesce(excluded.tipo, public.courses.tipo), postbeca_prevista = coalesce(excluded.postbeca_prevista, public.courses.postbeca_prevista);\n`;
}
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  writeFileSync(join(ROOT, 'supabase/seed.sql'), seedSql(JSON.parse(readFileSync(join(ROOT, 'src/data/courses.json'), 'utf8'))));
  console.log('supabase/seed.sql generado');
}
