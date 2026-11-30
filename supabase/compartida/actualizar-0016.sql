-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0016 (PostBeca por modulos) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.course_funds') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.postbecas_matricula_estado') is not null then raise exception 'La actualizacion 0016 ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
-- PlacetaEDU · la PostBeca se reparte por partes (modulos y examen final): solo las aprobadas.
-- Cisco: 200 Pz por curso superado (lo confirma administracion). Cursos propios: 300 Pz como maximo.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0016_postbeca_modulos.down.sql.
alter table placetaedu.postbecas add column pagado numeric(12,2) not null default 0;   -- total ya emitido de esa matricula
update placetaedu.postbecas set pagado = importe where estado = 'emitida';
create index postbecas_matricula_estado on placetaedu.postbecas (estado);

create table placetaedu.cisco_passed (   -- el certificado lo expide Cisco: administracion confirma que se ha superado
  enrollment_id uuid primary key references placetaedu.enrollments (id),
  confirmed_by uuid not null references placetaedu.users (id),
  confirmed_at timestamptz not null default now()
);
alter table placetaedu.cisco_passed enable row level security;
revoke all on placetaedu.cisco_passed from public, anon, edu_user;
create function placetaedu.admin_cisco_passed(eid uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  if not exists (select 1 from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id and c.modality = 'cisco'
                  where e.id = eid and e.status in ('active', 'completed') and e.user_id <> placetaedu.uid()) then
    raise exception 'Matricula Cisco no valida (nadie confirma la suya)' using errcode = 'P0001'; end if;
  insert into placetaedu.cisco_passed (enrollment_id, confirmed_by) values (eid, placetaedu.uid()) on conflict do nothing;
  perform placetaedu.write_audit('cisco.passed', 'enrollment', eid::text, '{}'::jsonb);
end $$;
revoke all on function placetaedu.admin_cisco_passed(uuid) from public, anon, edu_user;
grant execute on function placetaedu.admin_cisco_passed(uuid) to edu_user;

-- Partes de un curso. Propios: cada modulo con actividades obligatorias o calificadas y cada examen final.
-- Un modulo se aprueba con todas hechas y las calificadas con la nota minima. Cisco: una sola parte.
create function placetaedu.module_progress(eid uuid) returns table (aprobados int, total int)
language sql stable security definer set search_path = '' as $$
  with e as (select en.id, en.user_id, c.id as course_id, c.modality, c.passing_grade from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id where en.id = eid),
  partes as (
    select bool_and(p.activity_id is not null and (not a.graded or coalesce(p.score, -1) >= coalesce(a.min_score, e.passing_grade))) as ok
      from e join placetaedu.activities a on a.course_id = e.course_id and a.module_id is not null and (a.required or a.graded)
      left join placetaedu.activity_progress p on p.activity_id = a.id and p.user_id = e.user_id
     where e.modality <> 'cisco' group by a.module_id
    union all
    select exists (select 1 from placetaedu.exam_attempts t where t.exam_id = x.id and t.user_id = e.user_id and t.status in ('submitted', 'expired')
                    and t.review <> 'invalid' and t.score >= coalesce(x.min_score, e.passing_grade))
      from e join placetaedu.exams x on x.course_id = e.course_id where e.modality <> 'cisco'
    union all
    select exists (select 1 from placetaedu.cisco_passed k where k.enrollment_id = e.id) from e where e.modality = 'cisco')
  select (count(*) filter (where ok))::int, count(*)::int from partes;
$$;
-- Total que reparte un curso: nulo si no tiene fondo.
create function placetaedu.postbeca_total(cid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select case when c.modality = 'cisco' then 200 else least(f.importe, 300) end
    from placetaedu.course_funds f join placetaedu.courses c on c.id = f.course_id where f.course_id = cid;
$$;
-- Lo que falta por pagar (nunca negativo; redondeo a la baja).
create function placetaedu.postbeca_due(eid uuid) returns numeric
language sql stable security definer set search_path = '' as $$
  select greatest(coalesce((select trunc(placetaedu.postbeca_total(e.course_id) * m.aprobados / nullif(m.total, 0), 2)
      from placetaedu.enrollments e cross join lateral placetaedu.module_progress(e.id) m where e.id = eid), 0)
    - coalesce((select x.pagado from placetaedu.postbecas x where x.enrollment_id = eid), 0), 0);
$$;
revoke all on function placetaedu.module_progress(uuid), placetaedu.postbeca_total(uuid), placetaedu.postbeca_due(uuid) from public, anon, edu_user;

-- Cualquier curso puede tener fondo: lo decide administracion.
create or replace function placetaedu.admin_set_course_fund(cid uuid, nuevo_fondo uuid, nuevo_importe numeric) returns void
language plpgsql security definer set search_path = '' as $$
declare modo text;
begin
  perform placetaedu.require_admin();
  select modality into modo from placetaedu.courses where id = cid;
  if modo is null then raise exception 'Curso no valido' using errcode = 'P0001'; end if;
  if nuevo_fondo is null then delete from placetaedu.course_funds where course_id = cid;
  else
    if modo = 'cisco' then nuevo_importe := 200;
    elsif nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe > 300 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
    insert into placetaedu.course_funds (course_id, fondo, importe) values (cid, nuevo_fondo, nuevo_importe)
    on conflict (course_id) do update set fondo = excluded.fondo, importe = excluded.importe, updated_at = now();
  end if;
  perform placetaedu.write_audit('course.fund', 'course', cid::text, jsonb_build_object('fondo', nuevo_fondo, 'importe', nuevo_importe));
end $$;
drop function placetaedu.postbeca_list(text);
create function placetaedu.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text, curso_fondo uuid, curso_importe numeric, aprobados int, modulos int, pagado numeric, pendiente numeric, cisco boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle, f.fondo, f.importe, m.aprobados, m.total, coalesce(x.pagado, 0), placetaedu.postbeca_due(e.id), c.modality = 'cisco'
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.module_progress(e.id) m left join placetaedu.placetaid_links l on l.user_id = e.user_id left join placetaedu.bank_accounts b on b.user_id = e.user_id
    left join placetaedu.postbecas x on x.enrollment_id = e.id left join placetaedu.course_funds f on f.course_id = c.id
   where e.status in ('active', 'completed') and ((f.course_id is not null and (m.aprobados > 0 or c.modality = 'cisco')) or x.enrollment_id is not null) order by (placetaedu.postbeca_due(e.id) > 0 or x.estado = 'procesando') desc, p.display_name limit 500;
end $$;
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
    select cf.fondo into f from placetaedu.course_funds cf where cf.course_id = e.course_id;
    debe := placetaedu.postbeca_due(eid);
    if f is null or f <> nuevo_fondo then raise exception 'Usa el fondo guardado en el curso' using errcode = 'P0001'; end if;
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
create or replace function placetaedu.postbeca_update(hash text, eid uuid, nuevo_estado text, nuevo_objetivo numeric, nuevo_beneficiario uuid, texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  update placetaedu.postbecas set estado = nuevo_estado, objetivo = coalesce(objetivo, nuevo_objetivo), beneficiario = coalesce(nuevo_beneficiario, beneficiario), detalle = left(texto, 300), updated_at = now(),
         pagado = pagado + case when nuevo_estado = 'emitida' then importe else 0 end
   where enrollment_id = eid and estado = 'procesando';
  if not found then raise exception 'Pago no encontrado' using errcode = 'P0002'; end if;
  if nuevo_estado <> 'procesando' then
    insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (a.user_id, 'postbeca.' || nuevo_estado, 'enrollment', eid::text);
  end if;
end $$;


revoke execute on function placetaedu.postbeca_list(text) from edu_user;
commit;
