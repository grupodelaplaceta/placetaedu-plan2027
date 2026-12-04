-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- PlacetaEDU en el esquema public: aplica 0030 (certificado automatico, curso en solo lectura y PostBeca al momento). Requiere 0029. Todo o nada.
-- ESTADO: propuesta pendiente de aprobacion humana (ADR 0008). Antes: copia de seguridad.
begin;
do $$ begin
  if to_regclass('public.support_threads') is null then raise exception 'Falta aplicar hasta 0029 (aplicar-0027-0029.sql)'; end if;
  if to_regclass('public.postbeca_sync_reservada') is not null then raise exception '0030 ya esta aplicada'; end if;
end $$;
-- PlacetaEDU · certificado automatico, curso en solo lectura tras certificar y PostBeca al momento.
-- ESTADO: propuesta pendiente de aprobacion humana (DEVAI, ADR 0008). Sin aplicar en Supabase.
-- Reversion: 0030_certificado_y_pagos.down.sql.

-- 1. Certificado automatico. El nucleo es el de issue_certificate (0006) sin la comprobacion de rol:
--    lo llaman administracion (issue_certificate) y los disparadores de nota (certificate_auto).
create function public.certificate_core(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare e public.enrollments; g record; c public.courses; pr public.profiles; grp public.groups; cid uuid; intento int := 0;
begin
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

create or replace function public.issue_certificate(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' then perform public.require_admin(); end if;
  return public.certificate_core(eid);
end $$;

-- Emite si la matricula ya esta superada. Nunca hace fallar la entrega que lo dispara: si algo va mal, lo recoge el barrido.
create function public.certificate_auto(eid uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare cid uuid;
begin
  if eid is null then return null; end if;
  select id into cid from public.certificates where enrollment_id = eid; if found then return cid; end if;
  if not exists (select 1 from public.enrollments where id = eid and status in ('active', 'completed')) then return null; end if;
  if (select g.passed from public.grade_of(eid) g) is not true then return null; end if;
  begin
    return public.certificate_core(eid);
  exception when others then
    raise warning 'certificado automatico de %: %', eid, sqlerrm;
    return null;
  end;
end $$;

create function public.certificate_from_progress() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public.certificate_auto(e.id)
     from public.activities a join public.enrollments e on e.course_id = a.course_id and e.user_id = new.user_id
    where a.id = new.activity_id;
  return null;
end $$;
create trigger progress_certificado after insert or update of score on public.activity_progress
  for each row execute function public.certificate_from_progress();

create function public.certificate_from_exam() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status in ('submitted', 'expired') then
    perform public.certificate_auto(e.id)
       from public.exams x join public.enrollments e on e.course_id = x.course_id and e.user_id = new.user_id
      where x.id = new.exam_id;
  end if;
  return null;
end $$;
create trigger exam_certificado after update of status, score, review on public.exam_attempts
  for each row execute function public.certificate_from_exam();

-- Barrido del servidor (cron de correos): matriculas superadas sin certificado, tambien las de antes de esta migracion.
create function public.certificate_sweep() returns int
language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  for r in select e.id from public.enrollments e
            where e.status in ('active', 'completed') and not exists (select 1 from public.certificates c where c.enrollment_id = e.id)
            order by e.last_activity_at desc nulls last limit 500 loop
    if public.certificate_auto(r.id) is not null then n := n + 1; end if;
    exit when n >= 50;
  end loop;
  return n;
end $$;

-- 2. Curso en solo lectura con el certificado vigente: se puede repasar, pero no entregar.
--    Lo emitido en la misma transaccion (issued_at = now()) no cierra la entrega que lo ha provocado.
--    Instructores y administracion (otra persona) pueden seguir corrigiendo; un certificado revocado reabre el curso.
create function public.course_closed(uid uuid, cid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.certificates c join public.enrollments e on e.id = c.enrollment_id
                  where c.user_id = uid and e.course_id = cid and c.revoked_at is null and c.issued_at < now());
$$;
create function public.course_closed_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
declare cid uuid;
begin
  if auth.uid() is not null and auth.uid() <> new.user_id then return new; end if;
  if tg_table_name = 'exam_attempts' then select course_id into cid from public.exams where id = new.exam_id;
  else select course_id into cid from public.activities where id = new.activity_id; end if;
  if public.course_closed(new.user_id, cid) then
    raise exception 'Ya tienes el certificado de este curso: queda en solo lectura' using errcode = 'P0003';
  end if;
  return new;
end $$;
create trigger progress_cerrado before insert or update on public.activity_progress for each row execute function public.course_closed_guard();
create trigger quiz_cerrado before insert on public.quiz_attempts for each row execute function public.course_closed_guard();
create trigger exam_cerrado before insert on public.exam_attempts for each row execute function public.course_closed_guard();
create trigger lab_cerrado before insert on public.lab_attempts for each row execute function public.course_closed_guard();

-- El laboratorio lo avisa antes de corregir (sin gastar entregas).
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
  if public.course_closed(uid, a.course_id) then
    raise exception 'Ya tienes el certificado de este curso: queda en solo lectura' using errcode = 'P0003'; end if;
  select count(*) into usados from public.lab_attempts where user_id = uid and activity_id = aid and at > now() - interval '24 hours';
  if usados >= 20 then raise exception 'Has llegado a las 20 entregas de hoy. Vuelve a intentarlo manana.' using errcode = 'P0001'; end if;
  return a.content ->> 'autocorreccion';
end $$;

-- 3. PostBeca. La plaza se apunta al matricularse (con el fondo y el maximo de ese momento) y se confirma
--    en Placeta One en la primera sincronizacion; cada modulo aprobado se paga al momento (api/postbecas.mjs).
alter table public.postbeca_sync add column reservada_at timestamptz, add column reserva_avisada boolean not null default false;
create index postbeca_sync_reservada on public.postbeca_sync (reservada_at) where reservada_at is not null;   -- tambien marca de la version (base compartida)

create function public.postbeca_reserva() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'active' then
    insert into public.postbeca_sync (enrollment_id, fondo, estado, maximo, detalle, reservada_at)
    select new.id, f.fondo, 'pendiente', coalesce(public.postbeca_total(f.course_id), 0),
           'Plaza apuntada al matricularse: se confirma en Placeta One al sincronizar.', now()
      from public.course_funds f where f.course_id = new.course_id
    on conflict (enrollment_id) do nothing;
  end if;
  return null;
end $$;
create trigger enrollment_reserva after insert on public.enrollments for each row execute function public.postbeca_reserva();

-- Igual que 0026, pero una plaza recien apuntada (sin intentos todavia) se confirma enseguida desde el navegador.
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
              or s.ganado <> coalesce(public.postbeca_earned(e.id), 0) or s.programado > 0))
       or (e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja'
         and coalesce(e.last_activity_at, e.created_at) < now() - interval '60 days'))
     -- Tras un intento reciente sin cambios no se insiste desde el navegador.
     and (solo is null or s.enrollment_id is null or s.updated_at = s.reservada_at or s.updated_at < now() - interval '60 seconds'
          or s.ganado <> coalesce(public.postbeca_earned(e.id), 0))
   order by s.updated_at nulls first, e.id limit 100;
$$;

-- Anota lo que ha dicho el banco y avisa: plaza confirmada, cada pago parcial y el pago final.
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
    update public.postbeca_sync set avisado = true, reserva_avisada = true where enrollment_id = eid;
  elsif nuevo_estado = 'ok' and s.pagado > coalesce(antes.pagado, 0) then
    insert into public.notifications (user_id, kind, title, body, data) values (quien, 'system', 'PostBeca: pago enviado',
      '«' || t || '»: te hemos enviado ' || (s.pagado - coalesce(antes.pagado, 0)) || ' Pz por lo que has aprobado. Llevas ' || s.pagado || ' de un máximo de ' || s.maximo || ' Pz.',
      jsonb_build_object('pago', s.pagado - coalesce(antes.pagado, 0), 'total', s.pagado, 'maximo', s.maximo));
    update public.postbeca_sync set reserva_avisada = true where enrollment_id = eid;
  elsif nuevo_estado = 'ok' and not s.reserva_avisada and s.maximo > 0 then
    insert into public.notifications (user_id, kind, title, body, data) values (quien, 'system', 'PostBeca: plaza reservada',
      '«' || t || '»: tu plaza en la PostBeca está guardada en Placeta One, hasta ' || s.maximo || ' Pz. Cobrarás cada parte en cuanto la apruebes.', jsonb_build_object('maximo', s.maximo));
    update public.postbeca_sync set reserva_avisada = true where enrollment_id = eid;
  end if;
  if antes.estado is distinct from nuevo_estado or antes.pagado is distinct from s.pagado or antes.programado is distinct from s.programado then
    insert into public.audit_log (actor_id, action, entity, entity_id, detail) values (null, 'postbeca.sync_' || nuevo_estado, 'enrollment', eid::text,
      jsonb_build_object('pagado', s.pagado, 'programado', s.programado));
  end if;
end $$;

-- Permisos: los nucleos y disparadores no se llaman desde el cliente; el barrido es del servidor.
revoke all on function public.certificate_core(uuid), public.certificate_auto(uuid), public.certificate_from_progress(), public.certificate_from_exam(),
  public.certificate_sweep(), public.course_closed_guard(), public.postbeca_reserva() from public, anon, authenticated;
revoke all on function public.course_closed(uuid, uuid) from public, anon;
grant execute on function public.course_closed(uuid, uuid) to authenticated;
grant execute on function public.certificate_sweep() to service_role;

commit;
