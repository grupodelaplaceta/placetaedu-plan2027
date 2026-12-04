// Genera supabase/seed-contenidos.sql (modulos, actividades y cuestionarios) desde supabase/contenidos/*.json y courses.json.
// Los contenidos contienen las respuestas correctas: viven fuera de src/ para que nunca se publiquen en el sitio.
import { readFileSync, writeFileSync, readdirSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { LABS, publico } from '../api/_lib/lab/ciber.mjs';
const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const KIND = { 'Teoría': 'theory', 'Vídeo': 'video', 'Imágenes': 'image', 'Cuestionario': 'quiz', 'Laboratorio': 'lab' };
const q = (s) => `'${String(s).replace(/'/g, "''")}'`;
const j = (o) => `${q(JSON.stringify(o))}::jsonb`;
// Identificadores estables: volver a aplicar la semilla actualiza sin duplicar ni borrar el progreso.
const uuid = (s) => { const h = createHash('sha256').update(s).digest('hex'); return `${h.slice(0, 8)}-${h.slice(8, 12)}-5${h.slice(13, 16)}-8${h.slice(17, 20)}-${h.slice(20, 32)}`; };

export function contenidosSql(courses, contenidos) {
  const out = ['-- Generado por scripts/gen-contenidos.mjs. No editar a mano. Se aplica despues de seed.sql.', '-- BORRADOR DIDACTICO: requiere revision pedagogica antes de publicarse.', 'begin;'];
  for (const k of contenidos) {
    const c = courses.find((x) => x.slug === k.curso);
    if (!c) throw new Error('Curso desconocido: ' + k.curso);
    const curso = `(select id from public.courses where slug = ${q(c.slug)})`;
    const evaluables = c.modules.flatMap((m) => m.units).filter((u) => u.kind === 'Cuestionario').length;
    const conPeso = Object.values(k.unidades).some((d) => d.peso != null);
    const usadas = new Set(); let pos = 0;
    c.modules.forEach((m, mi) => {
      const mid = uuid(`${c.slug}/m${mi}`);
      out.push(`insert into public.modules (id, course_id, position, title) values ('${mid}', ${curso}, ${mi}, ${q(m.title)}) on conflict (id) do update set title = excluded.title;`);
      for (const u of m.units) {
        const d = k.unidades[u.title];
        if (!d) throw new Error(`Falta el contenido de «${u.title}» en ${c.slug}`);
        usadas.add(u.title);
        const quiz = u.kind === 'Cuestionario', aid = uuid(`${c.slug}/a${pos}`);
        if (quiz !== Boolean(d.preguntas?.length) || (!quiz && !d.bloques?.length)) throw new Error(`Contenido incompatible con el tipo de «${u.title}»`);
        if (d.autocorreccion && u.kind !== 'Laboratorio') throw new Error(`Solo un laboratorio se corrige automaticamente: «${u.title}»`);
        if (d.interactivo && !LABS[d.interactivo]) throw new Error(`Laboratorio interactivo desconocido: ${d.interactivo}`);
        // Con pesos en el contenido (por ejemplo 10/15/15/40/20), se usan tal cual; si no, los cuestionarios se reparten 100.
        if (d.interactivo) d.autocorreccion = d.interactivo;
        const calificada = quiz || Boolean(d.autocorreccion), peso = conPeso ? (d.peso ?? 0) : quiz ? Number((100 / evaluables).toFixed(2)) : 0;
        // Los enunciados del laboratorio interactivo salen del corrector (api/_lib/lab/ciber.mjs): las claves no viajan nunca.
        const contenido = quiz ? {} : { ...(d.autocorreccion ? { autocorreccion: d.autocorreccion } : {}), ...(d.interactivo ? { interactivo: publico(d.interactivo) } : {}), bloques: d.bloques };
        out.push(`insert into public.activities (id, course_id, module_id, position, kind, title, content, graded, weight, min_score) values ('${aid}', ${curso}, '${mid}', ${pos}, '${KIND[u.kind]}', ${q(u.title)}, ${j(contenido)}, ${calificada}, ${peso}, ${d.minimo ?? 'null'}) on conflict (id) do update set title = excluded.title, content = excluded.content, graded = excluded.graded, weight = excluded.weight, min_score = excluded.min_score;`);
        (d.preguntas || []).forEach((p, i) => {
          if (!(p.ok >= 0 && p.ok < p.o.length)) throw new Error('Respuesta fuera de rango: ' + p.q);
          const qid = uuid(`${c.slug}/a${pos}/q${i}`), ids = p.o.map((_, n) => 'abcdef'[n]);
          out.push(`insert into public.quiz_questions (id, activity_id, position, prompt, options) values ('${qid}', '${aid}', ${i}, ${q(p.q)}, ${j(p.o.map((t, n) => ({ id: ids[n], text: t })))}) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;`);
          out.push(`insert into public.quiz_answer_keys (question_id, correct_option_id, explanation) values ('${qid}', '${ids[p.ok]}', ${q(p.e)}) on conflict (question_id) do update set correct_option_id = excluded.correct_option_id, explanation = excluded.explanation;`);
        });
        pos++;
      }
    });
    const sobran = Object.keys(k.unidades).filter((t) => !usadas.has(t));
    if (sobran.length) throw new Error('Contenido sin unidad en el temario: ' + sobran.join(', '));
    // Examen final (opcional): preguntas con clave en exam_answer_keys, que el cliente nunca lee.
    if (k.examen) {
      const x = k.examen, eid = uuid(`${c.slug}/examen`);
      if (!(x.preguntas?.length >= x.cuantas)) throw new Error(`El examen de ${c.slug} necesita al menos ${x.cuantas} preguntas`);
      out.push(`insert into public.exams (id, course_id, title, duration_minutes, question_count, max_attempts, weight, min_score) values ('${eid}', ${curso}, ${q(x.titulo || 'Examen final')}, ${x.minutos}, ${x.cuantas}, ${x.intentos || 1}, ${x.peso}, ${x.minimo ?? 'null'}) on conflict (id) do update set title = excluded.title, duration_minutes = excluded.duration_minutes, question_count = excluded.question_count, max_attempts = excluded.max_attempts, weight = excluded.weight, min_score = excluded.min_score;`);
      x.preguntas.forEach((p, i) => {
        if (!(p.ok >= 0 && p.ok < p.o.length)) throw new Error('Respuesta fuera de rango: ' + p.q);
        const qid = uuid(`${c.slug}/examen/q${i}`), ids = p.o.map((_, n) => 'abcdef'[n]);
        out.push(`insert into public.exam_questions (id, exam_id, prompt, options) values ('${qid}', '${eid}', ${q(p.q)}, ${j(p.o.map((t, n) => ({ id: ids[n], text: t })))}) on conflict (id) do update set prompt = excluded.prompt, options = excluded.options;`);
        out.push(`insert into public.exam_answer_keys (question_id, correct_option_id) values ('${qid}', '${ids[p.ok]}') on conflict (question_id) do update set correct_option_id = excluded.correct_option_id;`);
      });
    }
    if (conPeso) {
      const total = Object.values(k.unidades).reduce((s, d) => s + (d.peso ?? 0), 0) + (k.examen?.peso ?? 0);
      if (Math.abs(total - 100) > 0.01) throw new Error(`Los pesos de ${c.slug} suman ${total}, no 100`);
    }
    // Convocatorias del curso base: se crean una vez (copian el contenido de ese momento) y luego las gestiona administracion.
    // Las convocatorias ya creadas reciben las mejoras de la teoria (solo unidades no calificadas: lo evaluable no cambia a mitad de curso).
    out.push(`update public.activities n set content = b.content, title = b.title from public.activities b, public.courses cv where cv.convocatoria_de = ${curso} and n.course_id = cv.id and b.course_id = ${curso} and b.position = n.position and b.kind = n.kind and not n.graded and not b.graded and n.content is distinct from b.content;`);
    for (const v of c.convocatorias || []) {
      out.push(`do $$ begin if not exists (select 1 from public.courses where convocatoria_de = ${curso} and lower(convocatoria) = lower(${q(v.codigo)})) then perform public.convocatoria_crea(${curso}, ${q(v.codigo)}, ${v.plazas}, ${v.hasta ? q(v.hasta) : 'null'}, ${c.postbeca ?? 'null'}); end if; end $$;`);
    }
  }
  return out.concat('commit;', '').join('\n');
}
export const leeContenidos = () => readdirSync(join(ROOT, 'supabase/contenidos')).filter((f) => f.endsWith('.json')).sort().map((f) => JSON.parse(readFileSync(join(ROOT, 'supabase/contenidos', f), 'utf8')));
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  writeFileSync(join(ROOT, 'supabase/seed-contenidos.sql'), contenidosSql(JSON.parse(readFileSync(join(ROOT, 'src/data/courses.json'), 'utf8')), leeContenidos()));
  console.log('supabase/seed-contenidos.sql generado');
}
