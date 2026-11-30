-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0017 (asignar y pagar, tipos de curso) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.postbecas_matricula_estado') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.postbeca_assigned') is not null then raise exception 'La actualizacion 0017 ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
-- PlacetaEDU · asignar y pagar son dos pasos; tipo de curso (microcurso, curso, programa).
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0017_asignacion_postbeca.down.sql.
alter table placetaedu.courses add column tipo text check (tipo in ('microcurso', 'curso', 'programa'));   -- nulo: curso (Cisco: programa)
create function placetaedu.admin_set_course_type(cid uuid, nuevo text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  update placetaedu.courses set tipo = nuevo where id = cid;
  if not found then raise exception 'Curso no valido' using errcode = 'P0002'; end if;
  perform placetaedu.write_audit('course.type', 'course', cid::text, jsonb_build_object('tipo', nuevo));
end $$;
create function placetaedu.admin_course_types() returns table (course_id uuid, tipo text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select c.id, coalesce(c.tipo, case c.modality when 'cisco' then 'programa' else 'curso' end) from placetaedu.courses c;
end $$;
revoke all on function placetaedu.admin_set_course_type(uuid, text), placetaedu.admin_course_types() from public, anon, edu_user;
grant execute on function placetaedu.admin_set_course_type(uuid, text), placetaedu.admin_course_types() to edu_user;

create table placetaedu.postbeca_assigned (
  enrollment_id uuid primary key references placetaedu.enrollments (id),
  user_id uuid not null references placetaedu.users (id),
  fondo uuid not null,
  importe numeric(12,2) not null check (importe > 0),     -- lo que se pide asignar a esta matricula
  confirmado numeric(12,2) not null default 0,            -- lo que el banco ha aceptado
  estado text not null default 'pendiente' check (estado in ('pendiente', 'asignada', 'rechazada')),
  beneficiario uuid,
  detalle text,
  actor_id uuid not null references placetaedu.users (id),
  updated_at timestamptz not null default now()
);
alter table placetaedu.postbeca_assigned enable row level security;
revoke all on placetaedu.postbeca_assigned from public, anon, edu_user;

-- Reserva la asignacion y devuelve el total que debe tener la persona en ese fondo (figura una sola vez por fondo).
create function placetaedu.postbeca_assign(hash text, eid uuid) returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, total numeric)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; f uuid; n numeric; s placetaedu.postbeca_assigned;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  if a.dip is null then raise exception 'Vincula tu PlacetaID antes de asignar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from placetaedu.enrollments en
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes asignarte tu propia PostBeca' using errcode = '42501'; end if;
  select cf.fondo into f from placetaedu.course_funds cf where cf.course_id = e.course_id;
  n := placetaedu.postbeca_total(e.course_id);
  if f is null or n is null then raise exception 'El curso no tiene fondo e importe' using errcode = 'P0001'; end if;
  select * into s from placetaedu.postbeca_assigned where enrollment_id = eid for update;
  if s.confirmado > 0 and (s.fondo <> f or n < s.confirmado) then
    raise exception 'Ya esta asignada: cambiar de fondo o bajar el importe se hace en Placeta One' using errcode = 'P0001'; end if;
  insert into placetaedu.postbeca_assigned (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, n, a.user_id)
  on conflict (enrollment_id) do update set fondo = excluded.fondo, importe = excluded.importe, estado = 'pendiente', detalle = null, actor_id = excluded.actor_id, updated_at = now();
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.assign', 'enrollment', eid::text, jsonb_build_object('fondo', f, 'importe', n));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, f,
    (select sum(case when x.estado = 'rechazada' then x.confirmado else x.importe end) from placetaedu.postbeca_assigned x where x.user_id = e.user_id and x.fondo = f);
end $$;
create function placetaedu.postbeca_assigned_result(hash text, eid uuid, nuevo_estado text, nuevo_beneficiario uuid, texto text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.postbeca_admin(hash);
  update placetaedu.postbeca_assigned set estado = nuevo_estado, confirmado = case when nuevo_estado = 'asignada' then importe else confirmado end,
         beneficiario = coalesce(nuevo_beneficiario, beneficiario), detalle = left(texto, 300), updated_at = now()
   where enrollment_id = eid and estado = 'pendiente';
  if not found then raise exception 'Asignacion no encontrada' using errcode = 'P0002'; end if;
end $$;
revoke all on function placetaedu.postbeca_assign(text, uuid), placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_assign(text, uuid), placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text) to edu_server;

create or replace function placetaedu.postbeca_due(eid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select greatest(coalesce((select trunc(coalesce((select nullif(a.confirmado, 0) from placetaedu.postbeca_assigned a where a.enrollment_id = e.id), placetaedu.postbeca_total(e.course_id)) * m.aprobados / nullif(m.total, 0), 2)
      from placetaedu.enrollments e cross join lateral placetaedu.module_progress(e.id) m where e.id = eid), 0)
    - coalesce((select x.pagado from placetaedu.postbecas x where x.enrollment_id = eid), 0), 0);
$$;
drop function placetaedu.postbeca_list(text);
create function placetaedu.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric, aprobados int, modulos int, pagado numeric, pendiente numeric, cisco boolean, asignado numeric, asignacion text, aviso text, tipo text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle, coalesce(case when s.confirmado > 0 then s.fondo end, f.fondo), f.importe, m.aprobados, m.total, coalesce(x.pagado, 0), placetaedu.postbeca_due(e.id), c.modality = 'cisco', coalesce(s.confirmado, 0), s.estado, s.detalle, coalesce(c.tipo, case c.modality when 'cisco' then 'programa' else 'curso' end)
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.placetaid_links l on l.user_id = e.user_id left join placetaedu.bank_accounts b on b.user_id = e.user_id
    left join placetaedu.postbecas x on x.enrollment_id = e.id left join placetaedu.course_funds f on f.course_id = c.id left join placetaedu.postbeca_assigned s on s.enrollment_id = e.id
   where e.status in ('active', 'completed') and (f.course_id is not null or s.enrollment_id is not null or x.enrollment_id is not null) order by (placetaedu.postbeca_due(e.id) > 0 or x.estado = 'procesando') desc, p.display_name limit 500;
end $$;
revoke all on function placetaedu.postbeca_list(text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_list(text) to edu_server;
revoke all on function placetaedu.postbeca_list(text) from public, anon, edu_user;
grant execute on function placetaedu.postbeca_list(text) to edu_server;
create or replace function placetaedu.postbeca_claim(hash text, eid uuid, nuevo_fondo uuid, nuevo_importe numeric)
returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, importe numeric, objetivo numeric, intento int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; x placetaedu.postbecas; f uuid; debe numeric;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  if a.dip is null then raise exception 'Vincula tu PlacetaID antes de pagar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, en.course_id, l.dip, b.iban_enc into e from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null
   where en.id = eid and en.status in ('active', 'completed');
  if e.id is null then raise exception 'La matricula no esta lista: activa, con PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes pagarte tu propia PostBeca' using errcode = '42501'; end if;
  if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
  select * into x from placetaedu.postbecas where enrollment_id = eid for update;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando' and o.enrollment_id <> eid) then
    raise exception 'Resuelve antes el otro pago en curso de esta persona' using errcode = 'P0001'; end if;
  if x.estado = 'procesando' then   -- repeticion de un pago sin confirmar
    if x.fondo <> nuevo_fondo or x.importe <> nuevo_importe then raise exception 'Hay un pago sin confirmar: repitelo con el mismo fondo e importe' using errcode = 'P0001'; end if;
  else
    -- Pago nuevo: el fondo es el del curso y el importe, lo que corresponde a los modulos aprobados y no cobrados.
    select s.fondo into f from placetaedu.postbeca_assigned s where s.enrollment_id = eid and s.confirmado > 0;
    if f is null then raise exception 'Asigna antes la PostBeca' using errcode = 'P0001'; end if;
    debe := placetaedu.postbeca_due(eid);
    if f <> nuevo_fondo then raise exception 'Usa el fondo en el que se asigno' using errcode = 'P0001'; end if;
    if debe <= 0 then raise exception 'No hay modulos aprobados pendientes de pago' using errcode = 'P0001'; end if;
    if nuevo_importe <> debe then raise exception 'El importe pendiente ha cambiado: recarga la pagina' using errcode = 'P0001'; end if;
    if x.enrollment_id is null then
      insert into placetaedu.postbecas (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, f, debe, a.user_id) returning * into x;
    else
      update placetaedu.postbecas set fondo = f, importe = debe, objetivo = null, beneficiario = null, intento = intento + 1, estado = 'procesando', detalle = null, actor_id = a.user_id, updated_at = now()
       where enrollment_id = eid returning * into x;
    end if;
  end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.claim', 'enrollment', eid::text, jsonb_build_object('fondo', x.fondo, 'importe', x.importe));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, x.fondo, x.importe, x.objetivo, x.intento;
end $$;

revoke execute on function placetaedu.postbeca_list(text), placetaedu.postbeca_assign(text, uuid), placetaedu.postbeca_assigned_result(text, uuid, text, uuid, text) from edu_user;
commit;
