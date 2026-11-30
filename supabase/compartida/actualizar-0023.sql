-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0023 (pagos automaticos) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.postbeca_auto_actor') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.postbeca_sync') is not null then raise exception 'La actualizacion 0023 ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
-- PlacetaEDU · pagos automaticos: al empezar se inscribe con el maximo; lo aprobado se programa para el viernes siguiente;
-- al acabar se paga el resto al momento; matricula cancelada y 60 dias sin actividad: baja en el fondo (no se reclama lo pagado).
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0023_pagos_automaticos.down.sql.
create table placetaedu.postbeca_sync (
  enrollment_id uuid primary key references placetaedu.enrollments (id),
  fondo uuid,                                   -- fondo donde esta inscrita (no cambia aunque cambie el del curso)
  estado text not null check (estado in ('ok', 'pendiente', 'rechazada', 'baja')),
  maximo numeric(12,2) not null default 0,
  ganado numeric(12,2) not null default 0,
  pagado numeric(12,2) not null default 0,
  programado numeric(12,2) not null default 0,
  fecha date,
  avisado boolean not null default false,
  detalle text,
  updated_at timestamptz not null default now()
);
alter table placetaedu.postbeca_sync enable row level security;
revoke all on placetaedu.postbeca_sync from public, anon, edu_user;

-- Trabajo pendiente. Solo con los pagos activados; quien los activo no entra.
create function placetaedu.postbeca_work(solo uuid, solo_eid uuid) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.user_id, l.dip, b.iban_enc, coalesce(s.fondo, f.fondo), placetaedu.postbeca_total(c.id), coalesce(placetaedu.postbeca_earned(e.id), 0),
         m.total > 0 and m.aprobados = m.total, e.status = 'cancelled',
         exists (select 1 from placetaedu.course_funds o where o.fondo = f.fondo and o.course_id <> c.id)
    from placetaedu.postbeca_cron_actor() a
    cross join placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.course_funds f on f.course_id = c.id
    join placetaedu.profiles p on p.id = e.user_id join placetaedu.placetaid_links l on l.user_id = e.user_id
    left join placetaedu.bank_accounts b on b.user_id = e.user_id left join placetaedu.postbeca_sync s on s.enrollment_id = e.id
    cross join lateral placetaedu.module_progress(e.id) m
   where e.user_id <> a.user_id and (solo is null or e.user_id = solo) and (solo_eid is null or e.id = solo_eid)
     and (
       (e.status in ('active', 'completed') and p.status = 'active' and b.iban_enc is not null
         and not exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
         and (solo_eid is not null or s.enrollment_id is null or s.estado <> 'ok' or s.maximo <> placetaedu.postbeca_total(c.id)
              or s.ganado <> coalesce(placetaedu.postbeca_earned(e.id), 0) or (s.programado > 0 and s.fecha <= current_date)))
       or (e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja'
         and coalesce(e.last_activity_at, e.created_at) < now() - interval '60 days'))
     -- Tras un intento reciente sin cambios no se insiste desde el navegador.
     and (solo is null or s.enrollment_id is null or s.updated_at < now() - interval '60 seconds' or s.ganado <> coalesce(placetaedu.postbeca_earned(e.id), 0))
   order by s.updated_at nulls first, e.id limit 100;
$$;
create function placetaedu.postbeca_sync_cron() returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  return query select * from placetaedu.postbeca_work(null, null);
end $$;
create function placetaedu.postbeca_sync_own(hash text) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare quien uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  quien := placetaedu.session_user_id(hash);
  if quien is null then raise exception 'Sin sesion' using errcode = '42501'; end if;
  return query select * from placetaedu.postbeca_work(quien, null);
end $$;
create function placetaedu.postbeca_sync_admin(hash text, eid uuid) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  if eid is null then raise exception 'Falta la matricula' using errcode = 'P0001'; end if;
  return query select * from placetaedu.postbeca_work(null, eid);
end $$;
-- Anota lo que ha dicho el banco. Los valores nulos conservan lo anterior.
create function placetaedu.postbeca_sync_result(eid uuid, nuevo_estado text, nuevo_fondo uuid, nuevo_maximo numeric, nuevo_ganado numeric, nuevo_pagado numeric, nuevo_programado numeric, nueva_fecha date, acabado boolean, texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare antes placetaedu.postbeca_sync; s placetaedu.postbeca_sync; quien uuid; t text;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into antes from placetaedu.postbeca_sync where enrollment_id = eid for update;
  insert into placetaedu.postbeca_sync as x (enrollment_id, fondo, estado, maximo, ganado, pagado, programado, fecha, detalle)
  values (eid, nuevo_fondo, nuevo_estado, nuevo_maximo, nuevo_ganado, coalesce(nuevo_pagado, 0), coalesce(nuevo_programado, 0), nueva_fecha, left(texto, 300))
  on conflict (enrollment_id) do update set fondo = coalesce(excluded.fondo, x.fondo), estado = excluded.estado, maximo = excluded.maximo, ganado = excluded.ganado,
    pagado = coalesce(nuevo_pagado, x.pagado), programado = coalesce(nuevo_programado, x.programado),
    fecha = case when nuevo_programado is null then x.fecha else nueva_fecha end, detalle = excluded.detalle, updated_at = now()
  returning * into s;
  select e.user_id, c.title into quien, t from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id where e.id = eid;
  if nuevo_estado = 'ok' and acabado and s.pagado >= s.ganado and s.ganado > 0 and not s.avisado then
    insert into placetaedu.notifications (user_id, kind, title, body, data) values (quien, 'system', 'PostBeca enviada',
      'Curso «' || t || '» completado: has recibido ' || s.pagado || ' de un máximo de ' || s.maximo || ' Pz.', jsonb_build_object('total', s.pagado, 'maximo', s.maximo));
    update placetaedu.postbeca_sync set avisado = true where enrollment_id = eid;
  elsif nuevo_estado = 'ok' and s.programado > coalesce(antes.programado, 0) then
    insert into placetaedu.notifications (user_id, kind, title, body, data) values (quien, 'system', 'PostBeca preparada',
      '«' || t || '»: ' || s.programado || ' Pz preparados para el ' || to_char(s.fecha, 'DD/MM/YYYY') || '. Máximo del curso: ' || s.maximo || ' Pz.', jsonb_build_object('programado', s.programado, 'maximo', s.maximo));
  end if;
  if antes.estado is distinct from nuevo_estado or antes.pagado is distinct from s.pagado or antes.programado is distinct from s.programado then
    insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (null, 'postbeca.sync_' || nuevo_estado, 'enrollment', eid::text,
      jsonb_build_object('pagado', s.pagado, 'programado', s.programado));
  end if;
end $$;
create function placetaedu.postbeca_panel(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, aprobados int, modulos int, maximo numeric, ganado numeric, pagado numeric, programado numeric, fecha date, estado text, detalle text, cisco boolean, cisco_ok boolean, cancelada boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), m.aprobados, m.total, placetaedu.postbeca_total(c.id),
      coalesce(placetaedu.postbeca_earned(e.id), 0), coalesce(s.pagado, 0), coalesce(s.programado, 0), s.fecha, s.estado, s.detalle,
      c.modality = 'cisco', exists (select 1 from placetaedu.cisco_passed k where k.enrollment_id = e.id), e.status = 'cancelled'
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.placetaid_links l on l.user_id = e.user_id
    left join placetaedu.bank_accounts b on b.user_id = e.user_id left join placetaedu.postbeca_sync s on s.enrollment_id = e.id
    left join placetaedu.course_funds f on f.course_id = c.id
   where (e.status in ('active', 'completed') and f.course_id is not null) or s.enrollment_id is not null
   order by (s.estado = 'rechazada') desc nulls last, p.display_name limit 500;
end $$;
drop function placetaedu.my_postbecas();
create function placetaedu.my_postbecas() returns table (curso text, maximo numeric, aprobado numeric, recibido numeric, completo boolean, preparado numeric, fecha date)
language sql stable security definer set search_path = '' as $$
  select c.title, placetaedu.postbeca_total(c.id), placetaedu.postbeca_earned(e.id), coalesce(s.pagado, x.pagado, 0), m.total > 0 and m.aprobados = m.total, coalesce(s.programado, 0), s.fecha
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.course_funds f on f.course_id = c.id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.postbecas x on x.enrollment_id = e.id left join placetaedu.postbeca_sync s on s.enrollment_id = e.id
   where e.user_id = placetaedu.uid() and e.status in ('active', 'completed') order by c.title;
$$;
revoke all on function placetaedu.my_postbecas() from public, anon, edu_user;
grant execute on function placetaedu.my_postbecas() to edu_user;
create or replace function placetaedu.admin_set_course_fund(cid uuid, nuevo_fondo uuid, nuevo_importe numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare modo text;
begin
  perform placetaedu.require_admin();
  select modality into modo from placetaedu.courses where id = cid;
  if modo is null then raise exception 'Curso no valido' using errcode = 'P0001'; end if;
  if exists (select 1 from placetaedu.course_funds o where o.fondo = nuevo_fondo and o.course_id <> cid) then
    raise exception 'Ese fondo ya es de otro curso: cada curso necesita el suyo' using errcode = 'P0001'; end if;
  if nuevo_fondo is null then delete from placetaedu.course_funds where course_id = cid;
  else
    if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe > 300 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
    insert into placetaedu.course_funds (course_id, fondo, importe) values (cid, nuevo_fondo, nuevo_importe)
    on conflict (course_id) do update set fondo = excluded.fondo, importe = excluded.importe, updated_at = now();
  end if;
  perform placetaedu.write_audit('course.fund', 'course', cid::text, jsonb_build_object('fondo', nuevo_fondo, 'importe', nuevo_importe));
end $$;
revoke all on function placetaedu.postbeca_work(uuid, uuid), placetaedu.postbeca_sync_cron(), placetaedu.postbeca_sync_own(text), placetaedu.postbeca_sync_admin(text, uuid), placetaedu.postbeca_sync_result(uuid, text, uuid, numeric, numeric, numeric, numeric, date, boolean, text), placetaedu.postbeca_panel(text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_sync_cron(), placetaedu.postbeca_sync_own(text), placetaedu.postbeca_sync_admin(text, uuid), placetaedu.postbeca_sync_result(uuid, text, uuid, numeric, numeric, numeric, numeric, date, boolean, text), placetaedu.postbeca_panel(text) to edu_server;

revoke execute on function placetaedu.postbeca_sync_cron(), placetaedu.postbeca_sync_own(text), placetaedu.postbeca_sync_admin(text, uuid), placetaedu.postbeca_sync_result(uuid, text, uuid, numeric, numeric, numeric, numeric, date, boolean, text), placetaedu.postbeca_panel(text) from edu_user;
commit;
