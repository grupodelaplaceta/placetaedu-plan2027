-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0012 (segundo factor y panel) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.sessions') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.mfa') is not null then raise exception 'La actualizacion 0012 ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
-- PlacetaEDU · segundo factor propio (TOTP) para administracion y listados del panel.
-- ESTADO: propuesta, pendiente de aprobacion humana. Reversion: 0012_admin_mfa.down.sql.
create table placetaedu.mfa (
  user_id uuid primary key references placetaedu.users (id) on delete cascade,
  secret_enc text not null check (char_length(secret_enc) between 20 and 300),   -- cifrado por el servidor (AES-GCM)
  confirmed_at timestamptz,
  last_step bigint not null default 0,       -- un codigo no se puede reutilizar
  attempts int not null default 0,
  locked_until timestamptz
);
alter table placetaedu.sessions add column mfa_until timestamptz;

-- Cuenta de administracion de una sesion viva (nulo si no lo es). Uso interno.
create function placetaedu.mfa_admin_of(hash text) returns uuid
language sql stable security definer set search_path = '' as $$
  select s.user_id from placetaedu.sessions s join placetaedu.user_roles r on r.user_id = s.user_id and r.role = 'admin'
    join placetaedu.profiles p on p.id = s.user_id and p.status = 'active'
   where s.token_hash = hash and s.expires_at > now();
$$;
create function placetaedu.auth_session_aal(hash text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  return placetaedu.mfa_admin_of(hash) is not null and exists (select 1 from placetaedu.sessions where token_hash = hash and mfa_until > now());
end $$;
-- Guarda una clave nueva mientras no este confirmada. Devuelve falso si ya hay una confirmada.
create function placetaedu.auth_mfa_start(hash text, secreto text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := placetaedu.mfa_admin_of(hash);
  if uid is null then raise exception 'Solo administracion' using errcode = '42501'; end if;
  insert into placetaedu.mfa (user_id, secret_enc) values (uid, secreto)
  on conflict (user_id) do update set secret_enc = excluded.secret_enc, last_step = 0 where placetaedu.mfa.confirmed_at is null;
  return found;
end $$;
-- Cuenta el intento ANTES de comprobar el codigo: cinco seguidos bloquean 15 minutos.
create function placetaedu.auth_mfa_attempt(hash text) returns table (secret_enc text, last_step bigint, locked boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare uid uuid; m placetaedu.mfa;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := placetaedu.mfa_admin_of(hash);
  if uid is null then raise exception 'Solo administracion' using errcode = '42501'; end if;
  select * into m from placetaedu.mfa where user_id = uid for update;
  if not found then return; end if;
  if m.locked_until > now() then return query select null::text, 0::bigint, true; return; end if;
  update placetaedu.mfa set attempts = case when attempts >= 4 then 0 else attempts + 1 end,
         locked_until = case when attempts >= 4 then now() + interval '15 minutes' end where user_id = uid;
  return query select m.secret_enc, m.last_step, false;
end $$;
create function placetaedu.auth_mfa_success(hash text, step bigint) returns boolean
language plpgsql security definer set search_path = '' as $$
declare uid uuid;
begin
  if coalesce(placetaedu.role(), '') <> 'edu_server' then raise exception 'Solo servidor' using errcode = '42501'; end if;
  uid := placetaedu.mfa_admin_of(hash);
  if uid is null then return false; end if;
  update placetaedu.mfa set last_step = step, attempts = 0, locked_until = null, confirmed_at = coalesce(confirmed_at, now()) where user_id = uid and last_step < step;
  if not found then return false; end if;
  update placetaedu.sessions set mfa_until = now() + interval '1 hour' where token_hash = hash;
  insert into placetaedu.audit_log (actor_id, action, entity, entity_id) values (uid, 'mfa.verified', 'user', uid::text);
  return true;
end $$;

-- Listados del panel (exigen administracion con segundo factor)
create function placetaedu.admin_users() returns table (id uuid, name text, email text, status text, roles text[], created_at timestamptz)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select p.id, p.display_name, p.email, p.status, array(select r.role::text from placetaedu.user_roles r where r.user_id = p.id order by 1), p.created_at
    from placetaedu.profiles p order by p.created_at desc limit 500;
end $$;
create function placetaedu.admin_enrollments() returns table (id uuid, student text, email text, course text, status text, passed boolean, certificate_id uuid, code text, revoked boolean)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform placetaedu.require_admin();
  return query select e.id, p.display_name, p.email, c.title, e.status::text, coalesce(g.passed, false), ce.id, ce.verification_code, ce.revoked_at is not null
    from placetaedu.enrollments e join placetaedu.profiles p on p.id = e.user_id join placetaedu.courses c on c.id = e.course_id
    left join placetaedu.certificates ce on ce.enrollment_id = e.id left join lateral placetaedu.grade_of(e.id) g on true
   order by e.created_at desc limit 500;
end $$;

alter table placetaedu.mfa enable row level security;
revoke all on placetaedu.mfa from public, anon, edu_user;
revoke all on function placetaedu.mfa_admin_of(text), placetaedu.auth_session_aal(text), placetaedu.auth_mfa_start(text, text), placetaedu.auth_mfa_attempt(text), placetaedu.auth_mfa_success(text, bigint),
  placetaedu.admin_users(), placetaedu.admin_enrollments() from public, anon, edu_user;
grant execute on function placetaedu.auth_session_aal(text), placetaedu.auth_mfa_start(text, text), placetaedu.auth_mfa_attempt(text), placetaedu.auth_mfa_success(text, bigint) to edu_server;
grant execute on function placetaedu.admin_users(), placetaedu.admin_enrollments() to edu_user;

revoke execute on function placetaedu.auth_session_aal(text), placetaedu.auth_mfa_start(text, text), placetaedu.auth_mfa_attempt(text), placetaedu.auth_mfa_success(text, bigint) from edu_user;
commit;
