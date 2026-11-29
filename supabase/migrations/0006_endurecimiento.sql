-- PlacetaEDU · endurecimiento de permisos y correccion de calificaciones.
-- ESTADO: propuesta. Probada solo en PostgreSQL desechable (scripts/test-db.sh), no en Supabase. Cambia permisos y RLS:
-- requiere revision y aprobacion humana antes de aplicarse (AGENTS.md). Reversion: 0006_endurecimiento.down.sql.

-- 1. Nadie se pone su propia nota: el cliente solo puede marcar una unidad como hecha.
revoke insert, update on public.activity_progress from authenticated;
grant insert (user_id, activity_id) on public.activity_progress to authenticated;

create function public.set_activity_score(eid uuid, aid uuid, nota numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare e public.enrollments;
begin
  select * into e from public.enrollments where id = eid and status in ('active', 'completed');
  if not found or not exists (select 1 from public.activities a where a.id = aid and a.course_id = e.course_id and a.graded) then
    raise exception 'Matricula o actividad no validas' using errcode = 'P0002'; end if;
  if not (public.is_course_owner(e.course_id) and public.is_active_user()) then perform public.require_admin(); end if;
  if e.user_id = auth.uid() then raise exception 'No puedes calificarte' using errcode = '42501'; end if;
  if nota is null or nota not between 0 and 100 then raise exception 'Nota no valida' using errcode = 'P0001'; end if;
  insert into public.activity_progress (user_id, activity_id, score) values (e.user_id, aid, nota)
  on conflict (user_id, activity_id) do update set score = excluded.score;
  perform public.write_audit('activity.score', 'enrollment', eid::text, jsonb_build_object('activity', aid, 'score', nota));
end $$;

-- 2. Grupos: el instructor no ve ni cambia la aportacion interna, ni mueve el grupo a otro curso.
revoke select, insert, update on public.groups from authenticated;
grant select (id, course_id, instructor_id, center_name, code_hash, max_seats, expires_at, created_at, center_logo_path) on public.groups to authenticated;
grant insert (course_id, instructor_id, center_name, code_hash, max_seats, expires_at, center_logo_path) on public.groups to authenticated;
grant update (center_name, code_hash, max_seats, expires_at, center_logo_path) on public.groups to authenticated;
create function public.admin_groups() returns setof public.groups
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public.require_admin();
  return query select * from public.groups order by created_at desc;
end $$;

-- 3. Cuentas suspendidas: las funciones SECURITY DEFINER se saltan RLS, asi que se comprueba al escribir.
create function public.block_suspended() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is not null and not public.is_active_user() and not public.has_role('admin') then
    raise exception 'Cuenta suspendida' using errcode = '42501'; end if;
  return new;
end $$;
create trigger suspended_enroll before insert on public.enrollments for each row execute function public.block_suspended();
create trigger suspended_attempt before insert or update on public.exam_attempts for each row execute function public.block_suspended();
create trigger suspended_answer before insert or update on public.exam_answers for each row execute function public.block_suspended();

-- 4. Un intento caducado sin entregar puntua lo respondido a tiempo (antes quedaba sin nota).
create function public.score_expired_attempt() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'expired' and new.score is null then
    select round(100.0 * count(*) / array_length(new.question_order, 1), 2) into new.score
      from public.exam_answers an join public.exam_answer_keys k on k.question_id = an.question_id and k.correct_option_id = an.option_id
     where an.attempt_id = new.id and an.answered_at <= new.deadline_at;
    new.submitted_at := coalesce(new.submitted_at, new.deadline_at);
  end if;
  return new;
end $$;
create trigger attempt_expired before update on public.exam_attempts for each row execute function public.score_expired_attempt();

-- 5. Notas minimas por actividad y por examen (documentadas en docs/CAMPUS.md y no aplicadas).
create or replace function public.grade_of(eid uuid)
returns table (average numeric, graded_weight numeric, complete boolean, passed boolean, passing_grade numeric)
language sql stable security definer set search_path = '' as $$
  with e as (select * from public.enrollments where id = eid),
  items as (
    select a.weight, p.score, a.min_score from e join public.activities a on a.course_id = e.course_id and a.graded and a.weight > 0
      left join public.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
    union all
    select x.weight, (select max(t.score) from public.exam_attempts t where t.exam_id = x.id and t.user_id = e.user_id and t.status in ('submitted', 'expired') and t.review <> 'invalid'), x.min_score
      from e join public.exams x on x.course_id = e.course_id
  )
  select coalesce(round(sum(score * weight) / nullif(sum(weight) filter (where score is not null), 0), 2), 0),
         coalesce(sum(weight) filter (where score is not null), 0), bool_and(score is not null),
         bool_and(score is not null) and bool_and(min_score is null or coalesce(score, 0) >= min_score) and coalesce(sum(score * weight) / nullif(sum(weight), 0), 0) >= (select c.passing_grade from e join public.courses c on c.id = e.course_id),
         (select c.passing_grade from e join public.courses c on c.id = e.course_id)
    from items;
$$;

-- 6. Sin nada evaluable, "passed" es nulo: antes se emitia el certificado.
create or replace function public.issue_certificate(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare e public.enrollments; g record; c public.courses; pr public.profiles; grp public.groups; cid uuid; intento int := 0;
begin
  if coalesce(auth.role(), '') <> 'service_role' then perform public.require_admin(); end if;
  select * into e from public.enrollments where id = eid and status in ('active', 'completed');
  if not found then raise exception 'Matricula no valida' using errcode = 'P0002'; end if;
  select id into cid from public.certificates where enrollment_id = eid; if found then return cid; end if;
  select * into g from public.grade_of(eid);
  if g.passed is not true then raise exception 'La persona no ha superado el curso' using errcode = 'P0001'; end if;
  select * into c from public.courses where id = e.course_id;
  select * into pr from public.profiles where id = e.user_id;
  select * into grp from public.groups where id = e.group_id;
  loop
    begin
      insert into public.certificates (enrollment_id, user_id, course_id, holder_name, verification_code, final_score, min_score, modality, center_name, center_logo_path)
      values (eid, e.user_id, e.course_id, pr.display_name, 'PEDU-' || to_char(now(), 'YYYY') || '-' || upper(encode(extensions.gen_random_bytes(3), 'hex')),
              g.average, g.passing_grade, c.modality::text, grp.center_name, grp.center_logo_path) returning id into cid;
      exit;
    exception when unique_violation then intento := intento + 1; if intento > 3 then raise; end if;
    end;
  end loop;
  update public.enrollments set status = 'completed' where id = eid;
  return cid;
end $$;

-- 7. Aforo: sin carreras entre canjes y sin contar matriculas canceladas.
create or replace function public.redeem_enrollment_code(code text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare g public.groups; c public.courses; eid uuid; seats int;
begin
  if auth.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  select * into g from public.groups
   where code_hash = encode(extensions.digest(upper(trim(code)), 'sha256'), 'hex')
     and (expires_at is null or expires_at > now())
   for update;                                           -- serializa los canjes del mismo grupo (aforo)
  if not found then raise exception 'Codigo no valido' using errcode = 'P0002'; end if;
  select * into c from public.courses where id = g.course_id and status = 'published';
  if not found then raise exception 'Codigo no valido' using errcode = 'P0002'; end if;
  if g.max_seats is not null then
    select count(*) into seats from public.enrollments where group_id = g.id and status <> 'cancelled';
    if seats >= g.max_seats then raise exception 'Grupo completo' using errcode = 'P0001'; end if;
  end if;
  insert into public.enrollments (course_id, group_id, user_id, status)
  values (c.id, g.id, auth.uid(), 'active')
  on conflict (course_id, user_id) do nothing
  returning id into eid;
  return eid;
end $$;

revoke all on function public.set_activity_score(uuid, uuid, numeric), public.admin_groups(), public.block_suspended(), public.score_expired_attempt()
  from public, anon, authenticated;
grant execute on function public.set_activity_score(uuid, uuid, numeric), public.admin_groups() to authenticated;   -- comprueban el rol dentro
