-- Reversion de 0006_endurecimiento.sql. REABRE fallos de seguridad: solo con aprobacion humana (Art. 59).
drop trigger if exists attempt_expired on public.exam_attempts;
drop trigger if exists suspended_answer on public.exam_answers;
drop trigger if exists suspended_attempt on public.exam_attempts;
drop trigger if exists suspended_enroll on public.enrollments;
drop function if exists public.score_expired_attempt(), public.block_suspended(), public.admin_groups(), public.set_activity_score(uuid, uuid, numeric);
revoke select, insert, update on public.groups from authenticated;
grant select, insert, update on public.groups to authenticated;
grant insert, update on public.activity_progress to authenticated;

create or replace function public.grade_of(eid uuid)
returns table (average numeric, graded_weight numeric, complete boolean, passed boolean, passing_grade numeric)
language sql stable security definer set search_path = '' as $$
  with e as (select * from public.enrollments where id = eid),
  items as (
    select a.weight, p.score from e join public.activities a on a.course_id = e.course_id and a.graded and a.weight > 0
      left join public.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
    union all
    select x.weight, (select max(t.score) from public.exam_attempts t where t.exam_id = x.id and t.user_id = e.user_id and t.status in ('submitted', 'expired') and t.review <> 'invalid')
      from e join public.exams x on x.course_id = e.course_id
  )
  select coalesce(round(sum(score * weight) / nullif(sum(weight) filter (where score is not null), 0), 2), 0),
         coalesce(sum(weight) filter (where score is not null), 0), bool_and(score is not null),
         bool_and(score is not null) and coalesce(sum(score * weight) / nullif(sum(weight), 0), 0) >= (select c.passing_grade from e join public.courses c on c.id = e.course_id),
         (select c.passing_grade from e join public.courses c on c.id = e.course_id)
    from items;
$$;

create or replace function public.issue_certificate(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare e public.enrollments; g record; c public.courses; pr public.profiles; grp public.groups; cid uuid; intento int := 0;
begin
  if coalesce(auth.role(), '') <> 'service_role' then perform public.require_admin(); end if;
  select * into e from public.enrollments where id = eid and status in ('active', 'completed');
  if not found then raise exception 'Matricula no valida' using errcode = 'P0002'; end if;
  select id into cid from public.certificates where enrollment_id = eid; if found then return cid; end if;
  select * into g from public.grade_of(eid);
  if not g.passed then raise exception 'La persona no ha superado el curso' using errcode = 'P0001'; end if;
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

create or replace function public.redeem_enrollment_code(code text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare g public.groups; c public.courses; eid uuid; seats int;
begin
  if auth.uid() is null then raise exception 'No autenticado' using errcode = '28000'; end if;
  select * into g from public.groups
   where code_hash = encode(extensions.digest(upper(trim(code)), 'sha256'), 'hex')
     and (expires_at is null or expires_at > now());
  if not found then raise exception 'Codigo no valido' using errcode = 'P0002'; end if;
  select * into c from public.courses where id = g.course_id and status = 'published';
  if not found then raise exception 'Codigo no valido' using errcode = 'P0002'; end if;
  if g.max_seats is not null then
    select count(*) into seats from public.enrollments where group_id = g.id;
    if seats >= g.max_seats then raise exception 'Grupo completo' using errcode = 'P0001'; end if;
  end if;
  insert into public.enrollments (course_id, group_id, user_id, status)
  values (c.id, g.id, auth.uid(), 'active')
  on conflict (course_id, user_id) do nothing
  returning id into eid;
  return eid;
end $$;
