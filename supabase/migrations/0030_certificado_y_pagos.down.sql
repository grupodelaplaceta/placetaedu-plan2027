-- Reversion de 0030_certificado_y_pagos.sql: certificado manual, curso abierto tras certificar y pagos de los viernes.
drop trigger if exists progress_certificado on public.activity_progress;
drop trigger if exists exam_certificado on public.exam_attempts;
drop trigger if exists progress_cerrado on public.activity_progress;
drop trigger if exists quiz_cerrado on public.quiz_attempts;
drop trigger if exists exam_cerrado on public.exam_attempts;
drop trigger if exists lab_cerrado on public.lab_attempts;
drop trigger if exists enrollment_reserva on public.enrollments;
drop function if exists public.certificate_sweep();
drop function if exists public.certificate_from_progress();
drop function if exists public.certificate_from_exam();
drop function if exists public.course_closed_guard();
drop function if exists public.postbeca_reserva();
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
drop function if exists public.certificate_auto(uuid);
drop function if exists public.certificate_core(uuid);
drop function if exists public.course_closed(uuid, uuid);
create or replace function public.lab_contexto(hash text, aid uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare uid uuid; a public.activities; usados int;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := public.session_user_id(hash);
  if uid is null then raise exception 'Sin sesion' using errcode = '28000'; end if;
  select * into a from public.activities where id = aid and kind = 'lab' and graded and content ? 'autocorreccion';
  if not found then raise exception 'Esta actividad no se corrige automaticamente' using errcode = 'P0002'; end if;
  if not exists (select 1 from public.enrollments e join public.courses c on c.id = e.course_id
                  where e.course_id = a.course_id and e.user_id = uid and e.status in ('active', 'completed') and c.status = 'published') then
    raise exception 'No estas matriculado en este curso' using errcode = '42501'; end if;
  select count(*) into usados from public.lab_attempts where user_id = uid and activity_id = aid and at > now() - interval '24 hours';
  if usados >= 20 then raise exception 'Has llegado a las 20 entregas de hoy. Vuelve a intentarlo manana.' using errcode = 'P0001'; end if;
  return a.content ->> 'autocorreccion';
end $$;
create or replace function public.postbeca_work(solo uuid, solo_eid uuid) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.user_id, l.dip, public.postbeca_iban(e.id), coalesce(s.fondo, f.fondo), public.postbeca_total(c.id), coalesce(public.postbeca_earned(e.id), 0),
         m.total > 0 and m.aprobados = m.total, e.status = 'cancelled',
         exists (select 1 from public.course_funds o where o.fondo = f.fondo and o.course_id <> c.id)
    from public.postbeca_cron_actor() a
    cross join public.enrollments e join public.courses c on c.id = e.course_id join public.course_funds f on f.course_id = c.id
    join public.profiles p on p.id = e.user_id join public.placetaid_links l on l.user_id = e.user_id
    left join public.bank_accounts b on b.user_id = e.user_id left join public.postbeca_sync s on s.enrollment_id = e.id
    cross join lateral public.module_progress(e.id) m
   where e.user_id <> a.user_id and (solo is null or e.user_id = solo) and (solo_eid is null or e.id = solo_eid)
     and (
       (e.status in ('active', 'completed') and p.status = 'active' and public.postbeca_iban(e.id) is not null
         and not exists (select 1 from public.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
         and (solo_eid is not null or s.enrollment_id is null or s.estado <> 'ok' or s.maximo <> public.postbeca_total(c.id)
              or s.ganado <> coalesce(public.postbeca_earned(e.id), 0) or (s.programado > 0 and s.fecha <= current_date)))
       or (e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja'
         and coalesce(e.last_activity_at, e.created_at) < now() - interval '60 days'))
     -- Tras un intento reciente sin cambios no se insiste desde el navegador.
     and (solo is null or s.enrollment_id is null or s.updated_at < now() - interval '60 seconds' or s.ganado <> coalesce(public.postbeca_earned(e.id), 0))
   order by s.updated_at nulls first, e.id limit 100;
$$;
create or replace function public.postbeca_sync_result(eid uuid, nuevo_estado text, nuevo_fondo uuid, nuevo_maximo numeric, nuevo_ganado numeric, nuevo_pagado numeric, nuevo_programado numeric, nueva_fecha date, acabado boolean, texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare antes public.postbeca_sync; s public.postbeca_sync; quien uuid; t text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into antes from public.postbeca_sync where enrollment_id = eid for update;
  insert into public.postbeca_sync as x (enrollment_id, fondo, estado, maximo, ganado, pagado, programado, fecha, detalle)
  values (eid, nuevo_fondo, nuevo_estado, nuevo_maximo, nuevo_ganado, coalesce(nuevo_pagado, 0), coalesce(nuevo_programado, 0), nueva_fecha, left(texto, 300))
  on conflict (enrollment_id) do update set fondo = coalesce(excluded.fondo, x.fondo), estado = excluded.estado, maximo = excluded.maximo, ganado = excluded.ganado,
    pagado = coalesce(nuevo_pagado, x.pagado), programado = coalesce(nuevo_programado, x.programado),
    fecha = case when nuevo_programado is null then x.fecha else nueva_fecha end, detalle = excluded.detalle, updated_at = now()
  returning * into s;
  select e.user_id, c.title into quien, t from public.enrollments e join public.courses c on c.id = e.course_id where e.id = eid;
  if nuevo_estado = 'ok' and acabado and s.pagado >= s.ganado and s.ganado > 0 and not s.avisado then
    insert into public.notifications (user_id, kind, title, body, data) values (quien, 'system', 'PostBeca enviada',
      'Curso «' || t || '» completado: has recibido ' || s.pagado || ' de un máximo de ' || s.maximo || ' Pz.', jsonb_build_object('total', s.pagado, 'maximo', s.maximo));
    update public.postbeca_sync set avisado = true where enrollment_id = eid;
  elsif nuevo_estado = 'ok' and s.programado > coalesce(antes.programado, 0) then
    insert into public.notifications (user_id, kind, title, body, data) values (quien, 'system', 'PostBeca preparada',
      '«' || t || '»: ' || s.programado || ' Pz preparados para el ' || to_char(s.fecha, 'DD/MM/YYYY') || '. Máximo del curso: ' || s.maximo || ' Pz.', jsonb_build_object('programado', s.programado, 'maximo', s.maximo));
  end if;
  if antes.estado is distinct from nuevo_estado or antes.pagado is distinct from s.pagado or antes.programado is distinct from s.programado then
    insert into public.audit_log (actor_id, action, entity, entity_id, detail) values (null, 'postbeca.sync_' || nuevo_estado, 'enrollment', eid::text,
      jsonb_build_object('pagado', s.pagado, 'programado', s.programado));
  end if;
end $$;
alter table public.postbeca_sync drop column if exists reservada_at, drop column if exists reserva_avisada;
revoke all on function public.issue_certificate(uuid) from public, anon;
grant execute on function public.issue_certificate(uuid) to authenticated;
