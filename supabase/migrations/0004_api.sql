-- PlacetaEDU · API publica de solo lectura (catalogo y cursos exclusivos de Placeta Joven).
-- ESTADO: propuesta sin ejecutar en PostgreSQL (No verificado). Reversion: 0004_api.down.sql.
-- Solo expone datos de catalogo de cursos publicados: nada personal. Sin acceso directo a tablas para anon.
create function public.pathways_public(aud public.course_audience default 'placeta_joven')
returns table (slug text, title text, summary text, description text, modality public.course_modality, hours int,
               audience public.course_audience, tone text, glyph text, objectives jsonb, syllabus jsonb, units int,
               passing_grade numeric, updated_note text)
language sql stable security definer set search_path = '' as $$
  select c.slug, c.title, c.summary, c.description, c.modality, c.hours, c.audience, c.tone, c.glyph, c.objectives, c.syllabus,
         coalesce((select sum(jsonb_array_length(m -> 'units'))::int from jsonb_array_elements(c.syllabus) m), 0),
         c.passing_grade, null::text
    from public.courses c
   where c.status = 'published' and c.audience = aud
   order by c.title;
$$;
revoke all on function public.pathways_public(public.course_audience) from public;
grant execute on function public.pathways_public(public.course_audience) to anon, authenticated;
