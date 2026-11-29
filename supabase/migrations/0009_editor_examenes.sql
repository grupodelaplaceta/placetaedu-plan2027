-- PlacetaEDU · el responsable de un curso (o administracion con MFA) crea o sustituye su examen final.
-- ESTADO: aprobada (docs/decisions/0005), sin aplicar en Supabase; probada solo en PostgreSQL desechable.
-- Reversion: 0009_editor_examenes.down.sql.

-- preguntas: [{"prompt":"...","options":["...","..."],"correct":0}]
create function public.save_exam(cid uuid, minutos int, por_intento int, intentos int, peso numeric, preguntas jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare eid uuid; qid uuid; q jsonb; total int; n int; opciones jsonb;
begin
  if auth.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  if not (public.is_course_owner(cid) and public.has_role('instructor') and public.is_active_user()) then perform public.require_admin(); end if;
  if preguntas is null or jsonb_typeof(preguntas) <> 'array' then raise exception 'Preguntas no validas' using errcode = 'P0001'; end if;
  total := jsonb_array_length(preguntas);
  if total not between 1 and 200 or por_intento is null or por_intento not between 1 and total
     or minutos is null or minutos not between 1 and 360 or intentos is null or intentos not between 1 and 10
     or peso is null or peso <= 0 or peso > 100 then
    raise exception 'Revisa la duracion, los intentos, el peso y el numero de preguntas' using errcode = 'P0001'; end if;
  perform 1 from public.courses where id = cid for update;
  if not found then raise exception 'Curso no encontrado' using errcode = 'P0002'; end if;
  select id into eid from public.exams where course_id = cid for update;
  if eid is not null and exists (select 1 from public.exam_attempts where exam_id = eid) then
    raise exception 'El examen ya tiene intentos y no se puede sustituir' using errcode = 'P0001'; end if;
  insert into public.exams (course_id, duration_minutes, question_count, max_attempts, weight)
  values (cid, minutos, por_intento, intentos, peso)
  on conflict (course_id) do update set duration_minutes = excluded.duration_minutes, question_count = excluded.question_count,
    max_attempts = excluded.max_attempts, weight = excluded.weight
  returning id into eid;
  delete from public.exam_questions where exam_id = eid;
  for q in select * from jsonb_array_elements(preguntas) loop
    if jsonb_typeof(q -> 'options') is distinct from 'array' or jsonb_typeof(q -> 'correct') is distinct from 'number'
       or char_length(trim(coalesce(q ->> 'prompt', ''))) not between 3 and 500 then
      raise exception 'Pregunta no valida' using errcode = 'P0001'; end if;
    n := jsonb_array_length(q -> 'options');
    if n not between 2 and 6 or (q ->> 'correct') !~ '^[0-5]$' or (q ->> 'correct')::int >= n
       or exists (select 1 from jsonb_array_elements_text(q -> 'options') t where char_length(trim(coalesce(t, ''))) not between 1 and 300) then
      raise exception 'Cada pregunta necesita de 2 a 6 opciones y una correcta' using errcode = 'P0001'; end if;
    select jsonb_agg(jsonb_build_object('id', chr(96 + i::int), 'text', trim(t)) order by i) into opciones
      from jsonb_array_elements_text(q -> 'options') with ordinality as o(t, i);
    insert into public.exam_questions (exam_id, prompt, options) values (eid, trim(q ->> 'prompt'), opciones) returning id into qid;
    insert into public.exam_answer_keys (question_id, correct_option_id) values (qid, chr(97 + (q ->> 'correct')::int));
  end loop;
  perform public.write_audit('exam.save', 'course', cid::text, jsonb_build_object('preguntas', total));
  return eid;
end $$;
revoke all on function public.save_exam(uuid, int, int, int, numeric, jsonb) from public, anon, authenticated;
grant execute on function public.save_exam(uuid, int, int, int, numeric, jsonb) to authenticated;   -- comprueba el rol dentro
