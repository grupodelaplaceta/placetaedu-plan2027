-- PlacetaEDU · panel de instructor: alumnado, actividades por calificar, intentos de examen y grupos con codigo.
-- ESTADO: propuesta probada solo en PostgreSQL desechable. Expone nombres del alumnado a su instructor: requiere revision
-- y aprobacion humana. Reversion: 0008_instructor.down.sql.

-- Alumnado de mis grupos y de mis cursos. Solo nombre y avance: ni correo ni DIP.
create function public.instructor_roster()
returns table (enrollment_id uuid, course_id uuid, course_title text, center_name text, student text, units_done bigint, units_total bigint,
               average numeric, passed boolean, can_grade boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or not public.is_active_user() or not public.has_role('instructor') then
    raise exception 'Solo instructores' using errcode = '42501'; end if;
  return query
  select e.id, c.id, c.title, g.center_name, p.display_name,
         (select count(*) from public.activity_progress ap join public.activities a on a.id = ap.activity_id where a.course_id = c.id and a.required and ap.user_id = e.user_id),
         (select count(*) from public.activities a where a.course_id = c.id and a.required),
         gr.average, gr.passed, coalesce(c.owner_id = auth.uid(), false)
    from public.enrollments e
    join public.courses c on c.id = e.course_id
    join public.profiles p on p.id = e.user_id
    left join public.groups g on g.id = e.group_id
    cross join lateral public.grade_of(e.id) gr
   where e.status in ('active', 'completed') and e.user_id <> auth.uid() and (c.owner_id = auth.uid() or g.instructor_id = auth.uid())
   order by c.title, g.center_name, p.display_name;
end $$;

-- Grupo nuevo en un curso propio. El codigo se devuelve una sola vez; solo se guarda su huella.
create function public.create_group(cid uuid, centro text, plazas int default null) returns text
language plpgsql security definer set search_path = '' as $$
declare codigo text;
begin
  if auth.uid() is null or not public.is_active_user() or not public.has_role('instructor') or not public.is_course_owner(cid) then
    raise exception 'Solo el instructor del curso' using errcode = '42501'; end if;
  centro := trim(coalesce(centro, ''));
  if char_length(centro) not between 2 and 160 or (plazas is not null and plazas not between 1 and 1000) then
    raise exception 'Centro o plazas no validos' using errcode = 'P0001'; end if;
  codigo := 'PE-' || upper(encode(extensions.gen_random_bytes(5), 'hex'));
  insert into public.groups (course_id, instructor_id, center_name, code_hash, max_seats)
  values (cid, auth.uid(), centro, encode(extensions.digest(codigo, 'sha256'), 'hex'), plazas);
  return codigo;
end $$;

-- Correccion: exam_finish fallaba siempre (asignaba texto a una columna attempt_status) y ningun examen podia entregarse.
create or replace function public.exam_finish(aid uuid) returns numeric
language plpgsql security definer set search_path = '' as $$
declare a public.exam_attempts; ok int; nota numeric;
begin
  select * into a from public.exam_attempts where id = aid and user_id = auth.uid() and status = 'in_progress';
  if not found then raise exception 'Intento no valido' using errcode = 'P0001'; end if;
  select count(*) into ok from public.exam_answers an join public.exam_answer_keys k on k.question_id = an.question_id and k.correct_option_id = an.option_id
   where an.attempt_id = aid and an.answered_at <= a.deadline_at;
  nota := round(100.0 * ok / array_length(a.question_order, 1), 2);
  update public.exam_attempts set submitted_at = now(), score = nota, status = (case when now() > a.deadline_at then 'expired' else 'submitted' end)::public.attempt_status where id = aid;
  return nota;
end $$;

revoke all on function public.instructor_roster(), public.create_group(uuid, text, int) from public, anon, authenticated;
grant execute on function public.instructor_roster(), public.create_group(uuid, text, int) to authenticated;   -- comprueban el rol dentro
