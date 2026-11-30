-- PlacetaEDU · liquidacion de los viernes: se asigna (y el fondo paga) lo aprobado y pendiente, a nombre de quien la activa.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0020_liquidacion_viernes.down.sql.
create table public.postbeca_auto (
  unica boolean primary key default true check (unica),
  actor_id uuid not null references public.users (id),
  activada timestamptz not null default now()
);
alter table public.postbeca_auto enable row level security;
revoke all on public.postbeca_auto from public, anon, authenticated;

create function public.postbeca_assign_core(quien uuid, quien_dip text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare e record; f uuid; n numeric; s public.postbeca_assigned;
begin
  if quien_dip is null then raise exception 'Vincula tu PlacetaID antes de asignar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from public.enrollments en
    join public.profiles p on p.id = en.user_id and p.status = 'active' join public.placetaid_links l on l.user_id = en.user_id
    join public.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = quien or e.dip = quien_dip then raise exception 'No puedes asignarte tu propia PostBeca' using errcode = '42501'; end if;
  select cf.fondo into f from public.course_funds cf where cf.course_id = e.course_id;
  -- Solo se asigna lo aprobado: el fondo puede pagar en el mismo momento de asignar.
  select trunc(public.postbeca_total(e.course_id) * m.aprobados / nullif(m.total, 0), 2) into n from public.module_progress(eid) m;
  if n is not null and n <= 0 then raise exception 'Todavia no hay nada aprobado en ese curso' using errcode = 'P0001'; end if;
  if exists (select 1 from public.postbecas o where o.user_id = e.user_id and o.estado = 'procesando') then
    raise exception 'Resuelve antes el pago sin confirmar de esta persona' using errcode = 'P0001'; end if;
  if f is null or n is null then raise exception 'El curso no tiene fondo e importe' using errcode = 'P0001'; end if;
  select * into s from public.postbeca_assigned where enrollment_id = eid for update;
  if s.confirmado > 0 and (s.fondo <> f or n < s.confirmado) then
    raise exception 'Ya esta asignada: cambiar de fondo o bajar el importe se hace en Placeta One' using errcode = 'P0001'; end if;
  insert into public.postbeca_assigned (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, n, quien)
  on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'pendiente', detalle = null, actor_id = excluded.actor_id, updated_at = now();
  insert into public.audit_log (actor_id, action, entity, entity_id, detail) values (quien, 'postbeca.assign', 'enrollment', eid::text, jsonb_build_object('fondo', f, 'importe', n));
  return query select quien_dip, e.dip, e.iban_enc, e.user_id, f,
    (select sum(case when x.estado = 'rechazada' then x.confirmado else x.importe end) from public.postbeca_assigned x where x.user_id = e.user_id and x.fondo = f);
end $$;
create function public.postbeca_result_core(actor uuid, eid uuid, nuevo_estado text, nuevo_beneficiario uuid, texto text, modo text) returns void
language plpgsql security definer set search_path = '' as $$
declare s public.postbeca_assigned; t text; maximo numeric; m record;
begin
  update public.postbeca_assigned set estado = nuevo_estado, confirmado = case when nuevo_estado = 'asignada' then importe else confirmado end,
         beneficiario = coalesce(nuevo_beneficiario, beneficiario), detalle = left(texto, 300), updated_at = now()
   where enrollment_id = eid and estado = 'pendiente' returning * into s;
  if s.enrollment_id is null then raise exception 'Asignacion no encontrada' using errcode = 'P0002'; end if;
  -- Fondo que paga al asignar: lo asignado ya esta cobrado.
  if nuevo_estado = 'asignada' and modo = 'al_asignar' then
    insert into public.postbecas (enrollment_id, user_id, fondo, importe, estado, pagado, actor_id) values (eid, s.user_id, s.fondo, s.confirmado, 'emitida', s.confirmado, actor)
    on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'emitida', pagado = excluded.pagado, detalle = null, actor_id = excluded.actor_id, updated_at = now();
    insert into public.audit_log (actor_id, action, entity, entity_id, detail) values (actor, 'postbeca.autopago', 'enrollment', eid::text, jsonb_build_object('total', s.confirmado));
    select c.title, public.postbeca_total(c.id) into t, maximo from public.enrollments en join public.courses c on c.id = en.course_id where en.id = eid;
    select * into m from public.module_progress(eid);
    insert into public.notifications (user_id, kind, title, body, data) values (s.user_id, 'system', 'PostBeca enviada',
      case when m.aprobados = m.total then 'Curso «' || t || '» completado: has recibido el resto. Total ' || s.confirmado || ' de un máximo de ' || maximo || ' Pz.'
      else '«' || t || '»: llevas recibidos ' || s.confirmado || ' Pz de un máximo de ' || maximo || ' Pz. El resto llegará al aprobar lo que falta.' end,
      jsonb_build_object('total', s.confirmado, 'maximo', maximo));
  end if;
end $$;
create or replace function public.postbeca_assign(hash text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record;
begin
  select * into a from public.postbeca_admin(hash);
  return query select * from public.postbeca_assign_core(a.user_id, a.dip, eid);
end $$;
create or replace function public.postbeca_assigned_result(hash text, eid uuid, nuevo_estado text, nuevo_beneficiario uuid, texto text, modo text) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  select * into a from public.postbeca_admin(hash);
  perform public.postbeca_result_core(a.user_id, eid, nuevo_estado, nuevo_beneficiario, texto, modo);
end $$;

create function public.postbeca_auto_set(hash text, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  select * into a from public.postbeca_admin(hash);
  if activo and a.dip is null then raise exception 'Vincula tu PlacetaID antes de activar la liquidacion' using errcode = 'P0001'; end if;
  delete from public.postbeca_auto where unica;
  if activo then insert into public.postbeca_auto (actor_id) values (a.user_id); end if;
  insert into public.audit_log (actor_id, action, entity, entity_id) values (a.user_id, case when activo then 'postbeca.auto_on' else 'postbeca.auto_off' end, 'user', a.user_id::text);
end $$;
create function public.postbeca_auto_state(hash text) returns table (nombre text, activada timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform public.postbeca_admin(hash);
  return query select p.display_name, x.activada from public.postbeca_auto x join public.profiles p on p.id = x.actor_id;
end $$;
-- Quien autorizo, solo si sigue siendo administrador activo con DIP. Uso interno.
create function public.postbeca_cron_actor() returns table (user_id uuid, dip text)
language sql stable security definer set search_path = '' as $$
  select x.actor_id, l.dip from public.postbeca_auto x join public.user_roles r on r.user_id = x.actor_id and r.role = 'admin'
    join public.profiles p on p.id = x.actor_id and p.status = 'active' join public.placetaid_links l on l.user_id = x.actor_id;
$$;
create function public.postbeca_cron_list() returns table (enrollment_id uuid, fondo uuid)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into a from public.postbeca_cron_actor();
  if a.user_id is null then return; end if;
  return query select e.id, f.fondo from public.enrollments e join public.course_funds f on f.course_id = e.course_id
    join public.profiles p on p.id = e.user_id and p.status = 'active' join public.placetaid_links l on l.user_id = e.user_id
    join public.bank_accounts b on b.user_id = e.user_id and b.iban_enc is not null cross join lateral public.module_progress(e.id) m
    left join public.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and e.user_id <> a.user_id and l.dip <> a.dip and m.aprobados > 0
     and (s.enrollment_id is null or (s.fondo = f.fondo or s.confirmado = 0))
     and (s.estado is distinct from 'asignada' or trunc(public.postbeca_total(e.course_id) * m.aprobados / nullif(m.total, 0), 2) > s.confirmado)
     and not exists (select 1 from public.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
     and not exists (select 1 from public.postbecas o where o.user_id = e.user_id and o.estado = 'procesando')
   order by s.updated_at nulls first, e.id limit 200;
end $$;
create function public.postbeca_cron_assign(eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into a from public.postbeca_cron_actor();
  if a.user_id is null then raise exception 'La liquidacion automatica no esta activada' using errcode = '42501'; end if;
  return query select * from public.postbeca_assign_core(a.user_id, a.dip, eid);
end $$;
create function public.postbeca_cron_result(eid uuid, nuevo_estado text, nuevo_beneficiario uuid, texto text, modo text) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select * into a from public.postbeca_cron_actor();
  if a.user_id is null then raise exception 'La liquidacion automatica no esta activada' using errcode = '42501'; end if;
  perform public.postbeca_result_core(a.user_id, eid, nuevo_estado, nuevo_beneficiario, texto, modo);
end $$;
-- Lo que ve cada persona: maximo del curso, recibido y lo que falta.
create function public.my_postbecas() returns table (curso text, maximo numeric, aprobado numeric, recibido numeric, completo boolean)
language sql stable security definer set search_path = '' as $$
  select c.title, public.postbeca_total(c.id), trunc(public.postbeca_total(c.id) * m.aprobados / nullif(m.total, 0), 2), coalesce(x.pagado, 0), m.aprobados = m.total
    from public.enrollments e join public.courses c on c.id = e.course_id join public.course_funds f on f.course_id = c.id
    cross join lateral public.module_progress(e.id) m left join public.postbecas x on x.enrollment_id = e.id
   where e.user_id = auth.uid() and e.status in ('active', 'completed') order by c.title;
$$;
revoke all on function public.postbeca_assign_core(uuid, text, uuid), public.postbeca_result_core(uuid, uuid, text, uuid, text, text), public.postbeca_cron_actor(), public.postbeca_auto_set(text, boolean), public.postbeca_auto_state(text), public.postbeca_cron_list(), public.postbeca_cron_assign(uuid), public.postbeca_cron_result(uuid, text, uuid, text, text), public.my_postbecas() from public, anon, authenticated;
grant execute on function public.postbeca_auto_set(text, boolean), public.postbeca_auto_state(text), public.postbeca_cron_list(), public.postbeca_cron_assign(uuid), public.postbeca_cron_result(uuid, text, uuid, text, text) to service_role;
grant execute on function public.my_postbecas() to authenticated;
