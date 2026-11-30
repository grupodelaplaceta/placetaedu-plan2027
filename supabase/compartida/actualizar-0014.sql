-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0014 (PlacetaID y PostBecas) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.centers') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.postbecas') is not null then raise exception 'La actualizacion 0014 ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
-- PlacetaEDU · vinculacion con PlacetaID (DIP verificado), cuenta elegida en Placeta One y PostBecas.
-- ESTADO: propuesta, pendiente de aprobacion humana (y de revision del nivel DEVAI, ADR 0002). Reversion: 0014_postbecas.down.sql.
create table placetaedu.placetaid_links (
  user_id uuid primary key references placetaedu.users (id) on delete cascade,
  dip text not null unique check (dip ~ '^[0-9]{8}[A-Z]$'),   -- un DIP, una cuenta
  token_enc text not null check (char_length(token_enc) <= 8000),   -- cifrado por el servidor
  token_expires timestamptz not null,
  linked_at timestamptz not null default now()
);
create table placetaedu.bank_accounts (
  user_id uuid primary key references placetaedu.users (id) on delete cascade,
  selector_id text check (char_length(selector_id) <= 100),       -- solicitud abierta en Placeta One
  iban_enc text check (char_length(iban_enc) <= 400),
  iban_mask text check (char_length(iban_mask) <= 40),
  chosen_at timestamptz
);
create table placetaedu.postbecas (
  enrollment_id uuid primary key references placetaedu.enrollments (id),
  user_id uuid not null references placetaedu.users (id),
  fondo uuid not null,
  importe numeric(12,2) not null check (importe > 0),
  objetivo numeric(12,2),                    -- total asignado que se pide al banco (fijo para poder repetir)
  beneficiario uuid,
  intento int not null default 1,
  estado text not null default 'procesando' check (estado in ('procesando', 'emitida', 'rechazada')),
  detalle text,
  actor_id uuid not null references placetaedu.users (id),
  updated_at timestamptz not null default now()
);
-- Un solo pago en curso por persona: el total asignado en el fondo es por persona.
create unique index postbecas_en_curso on placetaedu.postbecas (user_id) where estado = 'procesando';

create function placetaedu.session_user_id(hash text) returns uuid
language sql stable security definer set search_path = '' as $$
  select s.user_id from placetaedu.sessions s join placetaedu.profiles p on p.id = s.user_id and p.status = 'active' where s.token_hash = hash and s.expires_at > now();
$$;
create function placetaedu.auth_placetaid_link(hash text, nuevo_dip text, token text, caduca timestamptz) returns text
language plpgsql security definer set search_path = '' as $$
declare uid uuid; actual text;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := placetaedu.session_user_id(hash);
  if uid is null then return 'sin_sesion'; end if;
  select dip into actual from placetaedu.placetaid_links where user_id = uid;
  if actual <> nuevo_dip then return 'otro_dip'; end if;
  if exists (select 1 from placetaedu.placetaid_links where dip = nuevo_dip and user_id <> uid)
     or exists (select 1 from placetaedu.profiles where dip = nuevo_dip and id <> uid) then return 'dip_en_uso'; end if;
  insert into placetaedu.placetaid_links (user_id, dip, token_enc, token_expires) values (uid, nuevo_dip, token, caduca)
  on conflict (user_id) do update set token_enc = excluded.token_enc, token_expires = excluded.token_expires;
  update placetaedu.profiles set dip = nuevo_dip where id = uid;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (uid, 'placetaid.link', 'user', uid::text);
  return 'ok';
end $$;
-- Entrar con PlacetaID: solo en una cuenta que ya lo tenga vinculado.
create function placetaedu.auth_placetaid_login(quien text, token text, caduca timestamptz, nuevo_hash text, horas int) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select l.user_id into uid from placetaedu.placetaid_links l join placetaedu.profiles p on p.id = l.user_id and p.status = 'active' where l.dip = quien;
  if uid is null then return false; end if;
  update placetaedu.placetaid_links set token_enc = token, token_expires = caduca where user_id = uid;
  insert into placetaedu.sessions (token_hash, user_id, expires_at) values (nuevo_hash, uid, now() + make_interval(hours => least(greatest(horas, 1), 720)));
  update placetaedu.users set last_login_at = now() where id = uid;
  return true;
end $$;
create function placetaedu.auth_account_context(hash text) returns table (user_id uuid, dip text, token_enc text, vigente boolean, selector_id text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  return query select l.user_id, l.dip, l.token_enc, l.token_expires > now(), b.selector_id
    from placetaedu.placetaid_links l left join placetaedu.bank_accounts b on b.user_id = l.user_id where l.user_id = placetaedu.session_user_id(hash);
end $$;
create function placetaedu.auth_selector_set(hash text, solicitud text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  select user_id into uid from placetaedu.placetaid_links where user_id = placetaedu.session_user_id(hash);
  if uid is null then return false; end if;
  insert into placetaedu.bank_accounts (user_id, selector_id) values (uid, solicitud) on conflict (user_id) do update set selector_id = excluded.selector_id;
  return true;
end $$;
create function placetaedu.auth_account_save(hash text, solicitud text, iban text, mascara text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid := placetaedu.session_user_id(hash);
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  update placetaedu.bank_accounts set iban_enc = iban, iban_mask = mascara, chosen_at = now(), selector_id = null where user_id = uid and selector_id = solicitud;
  if not found then return false; end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (uid, 'account.choose', 'user', uid::text);
  return true;
end $$;
create function placetaedu.my_placetaid() returns table (vinculado boolean, dip_oculto text, cuenta text)
language sql stable security definer set search_path = '' as $$
  select l.user_id is not null, case when l.dip is not null then '•••••' || right(l.dip, 4) end, b.iban_mask
    from (select placetaedu.uid() as id) yo left join placetaedu.placetaid_links l on l.user_id = yo.id left join placetaedu.bank_accounts b on b.user_id = yo.id;
$$;

-- Administracion con segundo factor, comprobada sobre la sesion; devuelve su DIP verificado.
create function placetaedu.postbeca_admin(hash text) returns table (user_id uuid, dip text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare uid uuid := placetaedu.mfa_admin_of(hash);
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  if uid is null or not exists (select 1 from placetaedu.sessions where token_hash = hash and mfa_until > now()) then
    raise exception 'Solo administracion con segundo factor' using errcode = '42501'; end if;
  return query select uid, (select l.dip from placetaedu.placetaid_links l where l.user_id = uid);
end $$;
create function placetaedu.postbeca_list(hash text) returns table (enrollment_id uuid, student text, course text, listo boolean, estado text, importe numeric, fondo uuid, detalle text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.postbeca_admin(hash);
  return query select e.id, p.display_name, c.title, (l.user_id is not null and b.iban_enc is not null), x.estado, x.importe, x.fondo, x.detalle
    from placetaedu.enrollments e join placetaedu.courses c on c.id = e.course_id and c.audience = 'placeta_joven' join placetaedu.profiles p on p.id = e.user_id
    cross join lateral placetaedu.grade_of(e.id) g left join placetaedu.placetaid_links l on l.user_id = e.user_id left join placetaedu.bank_accounts b on b.user_id = e.user_id
    left join placetaedu.postbecas x on x.enrollment_id = e.id
   where e.status in ('active', 'completed') and g.passed order by (x.estado = 'emitida') nulls first, p.display_name limit 500;
end $$;
-- Reserva el pago de una matricula. Si ya estaba en curso se repite con el mismo fondo e importe.
create function placetaedu.postbeca_claim(hash text, eid uuid, nuevo_fondo uuid, nuevo_importe numeric)
returns table (actor_dip text, dip text, iban_enc text, user_id uuid, fondo uuid, importe numeric, objetivo numeric, intento int)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare a record; e record; x placetaedu.postbecas;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  if a.dip is null then raise exception 'Vincula tu PlacetaID antes de pagar' using errcode = 'P0001'; end if;
  select en.id, en.user_id, l.dip, b.iban_enc into e from placetaedu.enrollments en join placetaedu.courses c on c.id = en.course_id and c.audience = 'placeta_joven'
    join placetaedu.profiles p on p.id = en.user_id and p.status = 'active' join placetaedu.placetaid_links l on l.user_id = en.user_id
    join placetaedu.bank_accounts b on b.user_id = en.user_id and b.iban_enc is not null cross join lateral placetaedu.grade_of(en.id) g
   where en.id = eid and en.status in ('active', 'completed') and g.passed;
  if e.id is null then raise exception 'La matricula no esta lista: curso superado, PlacetaID y cuenta' using errcode = 'P0001'; end if;
  if e.user_id = a.user_id or e.dip = a.dip then raise exception 'No puedes pagarte tu propia PostBeca' using errcode = '42501'; end if;
  if nuevo_importe is null or nuevo_importe <= 0 or nuevo_importe <> round(nuevo_importe, 2) then raise exception 'Importe no valido' using errcode = 'P0001'; end if;
  select * into x from placetaedu.postbecas where enrollment_id = eid for update;
  if x.estado = 'emitida' then raise exception 'Esta PostBeca ya esta emitida' using errcode = 'P0001'; end if;
  if exists (select 1 from placetaedu.postbecas o where o.user_id = e.user_id and o.estado = 'procesando' and o.enrollment_id <> eid) then
    raise exception 'Resuelve antes el otro pago en curso de esta persona' using errcode = 'P0001'; end if;
  if x.enrollment_id is null then
    insert into placetaedu.postbecas (enrollment_id, user_id, fondo, importe, actor_id) values (eid, e.user_id, nuevo_fondo, nuevo_importe, a.user_id) returning * into x;
  elsif x.estado = 'rechazada' then
    update placetaedu.postbecas set fondo = nuevo_fondo, importe = nuevo_importe, objetivo = null, beneficiario = null, intento = intento + 1, estado = 'procesando', detalle = null, actor_id = a.user_id, updated_at = now()
     where enrollment_id = eid returning * into x;
  elsif x.fondo <> nuevo_fondo or x.importe <> nuevo_importe then
    raise exception 'Hay un pago sin confirmar: repitelo con el mismo fondo e importe' using errcode = 'P0001';
  end if;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id, detail) values (a.user_id, 'postbeca.claim', 'enrollment', eid::text, jsonb_build_object('fondo', x.fondo, 'importe', x.importe));
  return query select a.dip, e.dip, e.iban_enc, e.user_id, x.fondo, x.importe, x.objetivo, x.intento;
end $$;
create function placetaedu.postbeca_update(hash text, eid uuid, nuevo_estado text, nuevo_objetivo numeric, nuevo_beneficiario uuid, texto text) returns void
language plpgsql security definer set search_path = '' as $$
declare a record;
begin
  select * into a from placetaedu.postbeca_admin(hash);
  update placetaedu.postbecas set estado = nuevo_estado, objetivo = coalesce(objetivo, nuevo_objetivo), beneficiario = coalesce(nuevo_beneficiario, beneficiario), detalle = left(texto, 300), updated_at = now()
   where enrollment_id = eid and estado = 'procesando';
  if not found then raise exception 'Pago no encontrado' using errcode = 'P0002'; end if;
  if nuevo_estado <> 'procesando' then
    insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (a.user_id, 'postbeca.' || nuevo_estado, 'enrollment', eid::text);
  end if;
end $$;

-- Programa Placeta Joven: lo marca administracion mientras PlacetaID no lo informe.
create function placetaedu.admin_set_placeta_joven(uid uuid, activo boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  update placetaedu.profiles set programs = case when activo then array_append(array_remove(programs, 'placeta_joven'), 'placeta_joven') else array_remove(programs, 'placeta_joven') end where id = uid;
  if not found then raise exception 'Cuenta no valida' using errcode = 'P0002'; end if;
  perform placetaedu.write_audit('program.placeta_joven', 'user', uid::text, jsonb_build_object('active', activo));
end $$;
create function placetaedu.admin_placeta_joven() returns setof uuid
language plpgsql security definer set search_path = '' as $$
begin
  perform placetaedu.require_admin();
  return query select id from placetaedu.profiles where 'placeta_joven' = any (programs);
end $$;

alter table placetaedu.placetaid_links enable row level security;
alter table placetaedu.bank_accounts enable row level security;
alter table placetaedu.postbecas enable row level security;
revoke all on placetaedu.placetaid_links, placetaedu.bank_accounts, placetaedu.postbecas from public, anon, edu_user;
revoke all on function placetaedu.session_user_id(text), placetaedu.auth_placetaid_link(text, text, text, timestamptz), placetaedu.auth_placetaid_login(text, text, timestamptz, text, int), placetaedu.auth_account_context(text), placetaedu.auth_selector_set(text, text), placetaedu.auth_account_save(text, text, text, text), placetaedu.postbeca_admin(text), placetaedu.postbeca_list(text), placetaedu.postbeca_claim(text, uuid, uuid, numeric), placetaedu.postbeca_update(text, uuid, text, numeric, uuid, text), placetaedu.my_placetaid(), placetaedu.admin_set_placeta_joven(uuid, boolean), placetaedu.admin_placeta_joven() from public, anon, edu_user;
grant execute on function placetaedu.auth_placetaid_link(text, text, text, timestamptz), placetaedu.auth_placetaid_login(text, text, timestamptz, text, int), placetaedu.auth_account_context(text), placetaedu.auth_selector_set(text, text), placetaedu.auth_account_save(text, text, text, text), placetaedu.postbeca_admin(text), placetaedu.postbeca_list(text), placetaedu.postbeca_claim(text, uuid, uuid, numeric), placetaedu.postbeca_update(text, uuid, text, numeric, uuid, text) to edu_server;
grant execute on function placetaedu.my_placetaid(), placetaedu.admin_set_placeta_joven(uuid, boolean), placetaedu.admin_placeta_joven() to edu_user;

revoke execute on function placetaedu.auth_placetaid_link(text, text, text, timestamptz), placetaedu.auth_placetaid_login(text, text, timestamptz, text, int), placetaedu.auth_account_context(text), placetaedu.auth_selector_set(text, text), placetaedu.auth_account_save(text, text, text, text), placetaedu.postbeca_admin(text), placetaedu.postbeca_list(text), placetaedu.postbeca_claim(text, uuid, uuid, numeric), placetaedu.postbeca_update(text, uuid, text, numeric, uuid, text) from edu_user;
commit;
