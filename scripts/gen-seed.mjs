// Genera supabase/seed.sql a partir de src/data/courses.json (los cursos de la plataforma, sin propietario).
import { readFileSync, writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const q = (s) => `'${String(s).replace(/'/g, "''")}'`;
const j = (o) => `${q(JSON.stringify(o))}::jsonb`;
export function seedSql(courses) {
  const filas = courses.map((c) => `(${[q(c.slug), q(c.title), q(c.summary), q(c.description), `${q(c.modality)}::public.course_modality`, "'published'::public.publish_status", c.hours,
    `${q(c.audience)}::public.course_audience`, q(c.tone), q(c.glyph), j(c.objectives), j(c.modules), c.min, q(c.progress)].join(', ')})`);
  return `-- Generado por scripts/gen-seed.mjs desde src/data/courses.json. No editar a mano.\n-- Cursos de la plataforma (sin propietario). Se aplica despues de las migraciones.\ninsert into public.courses\n  (slug, title, summary, description, modality, status, hours, audience, tone, glyph, objectives, syllabus, passing_grade, progress_mode)\nvalues\n${filas.join(',\n')}\non conflict (slug) do update set\n  title = excluded.title, summary = excluded.summary, description = excluded.description, modality = excluded.modality, hours = excluded.hours,\n  audience = excluded.audience, tone = excluded.tone, glyph = excluded.glyph, objectives = excluded.objectives, syllabus = excluded.syllabus,\n  passing_grade = excluded.passing_grade, progress_mode = excluded.progress_mode;\n`;
}
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  writeFileSync(join(ROOT, 'supabase/seed.sql'), seedSql(JSON.parse(readFileSync(join(ROOT, 'src/data/courses.json'), 'utf8'))));
  console.log('supabase/seed.sql generado');
}
