-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0018 (vouchers de 30 dias) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.postbeca_assigned') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.postbeca_vouchers') is not null then raise exception 'La actualizacion 0018 ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
-- PlacetaEDU · voucher de 30 dias: quien aprueba algo con PostBeca sin DIP vinculado debe vincular PlacetaID en ese plazo.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0018_vouchers_postbeca.down.sql.
create table placetaedu.postbeca_vouchers (
  enrollment_id uuid primary key references placetaedu.enrollments (id) on delete cascade,
  user_id uuid not null references placetaedu.users (id) on delete cascade,
  codigo text not null unique default 'PB-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10)),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '30 days',
  claimed_at timestamptz
);
alter table placetaedu.postbeca_vouchers enable row level security;
revoke all on placetaedu.postbeca_vouchers from public, anon, edu_user;

create function placetaedu.voucher_check(eid uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare e record; v placetaedu.postbeca_vouchers;
begin
  select en.id, en.user_id, c.title into e from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id
    join placetaedu.course_funds f on f.course_id = c.id
   where en.id = eid and en.status in ('active', 'completed') and not exists (select 1 from placetaedu.placetaid_links l where l.user_id = en.user_id);
  if e.id is null or (select m.aprobados from placetaedu.module_progress(eid) m) = 0 then return; end if;
  insert into placetaedu.postbeca_vouchers (enrollment_id, user_id) values (eid, e.user_id) on conflict do nothing returning * into v;
  if v.enrollment_id is null then return; end if;
  insert into placetaedu.notifications (user_id, kind, title, body, data) values (e.user_id, 'system', 'Tienes una PostBeca por reclamar',
    'Voucher ' || v.codigo || ' de «' || e.title || '». Antes del ' || to_char(v.expires_at at time zone 'Europe/Madrid', 'DD/MM/YYYY HH24:MI')
    || ': entra en «PostBeca», vincula tu PlacetaID y elige tu cuenta.', jsonb_build_object('voucher', v.codigo));
end $$;
create function placetaedu.on_voucher_progress() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_table_name = 'activity_progress' then
    perform placetaedu.voucher_check(e.id) from placetaedu.enrollments e join placetaedu.activities a on a.course_id = e.course_id where a.id = new.activity_id and e.user_id = new.user_id;
  elsif tg_table_name = 'exam_attempts' then
    perform placetaedu.voucher_check(e.id) from placetaedu.enrollments e join placetaedu.exams x on x.course_id = e.course_id where x.id = new.exam_id and e.user_id = new.user_id;
  elsif tg_table_name = 'cisco_passed' then
    perform placetaedu.voucher_check(new.enrollment_id);
  else
    perform placetaedu.voucher_check(e.id) from placetaedu.enrollments e where e.course_id = new.course_id;
  end if;
  return null;
end $$;
create trigger voucher_actividad after insert or update on placetaedu.activity_progress for each row execute function placetaedu.on_voucher_progress();
create trigger voucher_examen after insert or update on placetaedu.exam_attempts for each row execute function placetaedu.on_voucher_progress();
create trigger voucher_cisco after insert on placetaedu.cisco_passed for each row execute function placetaedu.on_voucher_progress();
create trigger voucher_fondo after insert or update on placetaedu.course_funds for each row execute function placetaedu.on_voucher_progress();

-- Vincular PlacetaID a tiempo reclama los vouchers vigentes.
create function placetaedu.on_voucher_claim() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  update placetaedu.postbeca_vouchers set claimed_at = now() where user_id = new.user_id and claimed_at is null and expires_at > now();
  return null;
end $$;
create trigger voucher_reclamo after insert on placetaedu.placetaid_links for each row execute function placetaedu.on_voucher_claim();
-- Un voucher caducado sin reclamar impide asignar esa beca.
create function placetaedu.on_voucher_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from placetaedu.postbeca_vouchers v where v.enrollment_id = new.enrollment_id and v.claimed_at is null and v.expires_at <= now()) then
    raise exception 'El voucher de esta beca ha caducado' using errcode = 'P0001'; end if;
  return new;
end $$;
create trigger voucher_vigente before insert on placetaedu.postbeca_assigned for each row execute function placetaedu.on_voucher_guard();

create function placetaedu.my_vouchers() returns table (curso text, codigo text, caduca timestamptz, estado text)
language sql stable security definer set search_path = '' as $$
  select c.title, v.codigo, v.expires_at, case when v.claimed_at is not null then 'reclamado' when v.expires_at > now() then 'pendiente' else 'caducado' end
    from placetaedu.postbeca_vouchers v join placetaedu.enrollments e on e.id = v.enrollment_id join placetaedu.courses c on c.id = e.course_id
   where v.user_id = placetaedu.uid() order by v.expires_at;
$$;
create function placetaedu.admin_vouchers() returns table (enrollment_id uuid, caduca timestamptz, estado text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select v.enrollment_id, v.expires_at, case when v.claimed_at is not null then 'reclamado' when v.expires_at > now() then 'pendiente' else 'caducado' end from placetaedu.postbeca_vouchers v;
end $$;
revoke all on function placetaedu.voucher_check(uuid), placetaedu.on_voucher_progress(), placetaedu.on_voucher_claim(), placetaedu.on_voucher_guard(), placetaedu.my_vouchers(), placetaedu.admin_vouchers() from public, anon, edu_user;
grant execute on function placetaedu.my_vouchers(), placetaedu.admin_vouchers() to edu_user;
-- Quien ya habia aprobado algo recibe su voucher ahora.
select placetaedu.voucher_check(e.id) from placetaedu.enrollments e join placetaedu.course_funds f on f.course_id = e.course_id;

commit;
