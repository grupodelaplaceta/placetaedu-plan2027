-- Reversion de 0028_curso_excel.sql. Vuelve a publicar los cursos anteriores y quita convocatorias, plazas y laboratorios automaticos.
update public.courses set status = 'published'
 where owner_id is null and status = 'archived' and slug in ('fundamentos-de-redes', 'ciberseguridad-esencial', 'python-esencial', 'primeros-pasos-con-ia', 'ofimatica-para-el-dia-a-dia',
   'seguridad-digital-basica', 'introduccion-a-la-programacion', 'competencia-digital-para-el-empleo', 'primer-empleo-digital', 'marca-personal-online', 'emprendimiento-digital');
drop function if exists public.lab_xlsx_registra(text, uuid, numeric, jsonb, text);
drop function if exists public.lab_xlsx_contexto(text, uuid);
drop table if exists public.lab_xlsx_attempts;
drop function if exists public.course_seats(uuid);
drop function if exists public.admin_convocatorias();
drop function if exists public.admin_ajusta_convocatoria(uuid, int, timestamptz);
drop function if exists public.admin_crea_convocatoria(uuid, text, int, timestamptz, numeric);
drop function if exists public.convocatoria_crea(uuid, text, int, timestamptz, numeric);
-- Las convocatorias creadas quedan como cursos normales; se quita el enlace con su curso base.
drop index if exists public.courses_convocatoria_unica;
create or replace function public.enroll_open_course(cid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare eid uuid;
begin
  if auth.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  insert into public.enrollments (course_id, user_id, status)
  select c.id, auth.uid(), 'active' from public.courses c
   where c.id = cid and c.modality = 'open' and c.status = 'published'
     and (c.audience = 'public' or c.audience::text = any ((select p.programs from public.profiles p where p.id = auth.uid())::text[]))
  on conflict (course_id, user_id) do nothing
  returning id into eid;
  return eid;
end $$;
alter table public.courses drop constraint if exists courses_convocatoria, drop column if exists postbeca_prevista, drop column if exists inscripcion_hasta,
  drop column if exists convocatoria, drop column if exists convocatoria_de, drop column if exists max_seats;
