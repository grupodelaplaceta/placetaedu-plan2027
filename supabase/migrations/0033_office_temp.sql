-- PlacetaEDU · dotaciones temporales de Microsoft 365 (cuentas @edu.laplaceta.org con Office web) para cursos de Office.
-- ESTADO: propuesta pendiente de aprobacion humana (DEVAI). Sin aplicar en Supabase. Reversion: 0033_office_temp.down.sql.
-- La contrasena inicial no se guarda en ningun sitio: solo va en el correo y el PDF de alta. Detalle en docs/OFFICE-TEMP.md.
-- El servidor solo usa las funciones office_temp_* (sin acceso a tablas); la persona y administracion leen sus filas.

-- 1. Cursos que dan cuenta temporal y fecha de cierre (red de seguridad del barrido diario).
--    Las convocatorias copian estas columnas del curso base: ends_at se ajusta en cada convocatoria.
alter table public.courses
  add column requiere_office_temp boolean not null default false,
  add column ends_at timestamptz;

create type public.office_temp_estado as enum ('pendiente', 'activa', 'borrada', 'error');
create type public.office_temp_motivo_baja as enum ('certificado_emitido', 'curso_finalizado', 'baja_manual', 'caducidad');

create table public.dotaciones_office_temp (
  id uuid primary key default gen_random_uuid(),
  usuario_id uuid not null references public.users (id) on delete restrict,      -- no se pierde la traza si hay cuenta viva
  curso_id uuid not null references public.courses (id) on delete restrict,
  enrollment_id uuid not null references public.enrollments (id) on delete restrict,
  email_personal text not null check (char_length(email_personal) between 3 and 254),
  upn_microsoft text not null unique check (upn_microsoft ~ '^[a-z0-9]+(\.[a-z0-9]+)*@[a-z0-9.-]+$'),
  microsoft_user_id uuid unique,
  estado public.office_temp_estado not null default 'pendiente',
  fecha_alta timestamptz not null default now(),
  fecha_baja timestamptz,
  motivo_baja public.office_temp_motivo_baja,
  pdf_generado boolean not null default false,
  correo_enviado boolean not null default false,
  intentos int not null default 0 check (intentos >= 0),
  ultimo_error text check (char_length(ultimo_error) <= 500),
  updated_at timestamptz not null default now(),
  check ((estado = 'borrada') = (fecha_baja is not null and motivo_baja is not null))
);
-- Una sola dotacion vigente por persona (de este u otro curso), aunque lleguen dos altas a la vez; 'error' cuenta como vigente.
create unique index dotaciones_office_temp_una_vigente
  on public.dotaciones_office_temp (usuario_id) where estado in ('pendiente', 'activa', 'error');
create index dotaciones_office_temp_curso on public.dotaciones_office_temp (curso_id, estado);
create index dotaciones_office_temp_matricula on public.dotaciones_office_temp (enrollment_id);

alter table public.dotaciones_office_temp enable row level security;
revoke all on public.dotaciones_office_temp from anon, authenticated;
grant select (id, curso_id, upn_microsoft, estado, fecha_alta, fecha_baja, motivo_baja) on public.dotaciones_office_temp to authenticated;
create policy dotaciones_office_temp_select_own on public.dotaciones_office_temp
  for select to authenticated using (usuario_id = auth.uid() or public.has_role('admin'));
-- Sin politicas de insert, update ni delete: solo escriben las funciones del servidor.

-- 2. Funciones del servidor (api/_lib/office/repo.mjs).
create function public.office_temp_matricula(eid uuid)
returns table (id uuid, usuario_id uuid, curso_id uuid, estado text, titulo text, requiere_office_temp boolean, ends_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select e.id, e.user_id, e.course_id, e.status::text, c.title, c.requiere_office_temp, c.ends_at
    from public.enrollments e join public.courses c on c.id = e.course_id where e.id = eid;
$$;

-- Correo personal verificado: el de la cuenta de Google con la que entra (users.google_sub).
create function public.office_temp_alumno(uid uuid)
returns table (email text, email_verificado boolean, nombre text)
language sql stable security definer set search_path = '' as $$
  select u.email, u.google_sub is not null and u.email is not null and coalesce(p.status::text, 'active') = 'active', coalesce(p.display_name, u.name)
    from public.users u left join public.profiles p on p.id = u.id where u.id = uid;
$$;

create function public.office_temp_vigente(uid uuid) returns setof public.dotaciones_office_temp
language sql stable security definer set search_path = '' as $$
  select * from public.dotaciones_office_temp where usuario_id = uid and estado in ('pendiente', 'activa', 'error') limit 1;
$$;

create function public.office_temp_upn_usado(upn text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.dotaciones_office_temp where lower(upn_microsoft) = lower(upn));
$$;

-- Alta en estado pendiente. Si la persona ya tiene una vigente, falla con unique_violation (409 en la API).
create function public.office_temp_crea(uid uuid, cid uuid, eid uuid, mail text, upn text) returns public.dotaciones_office_temp
language plpgsql security definer set search_path = '' as $$
declare d public.dotaciones_office_temp;
begin
  if not exists (select 1 from public.enrollments where id = eid and user_id = uid and course_id = cid) then
    raise exception 'Matricula no valida' using errcode = 'P0002';
  end if;
  insert into public.dotaciones_office_temp (usuario_id, curso_id, enrollment_id, email_personal, upn_microsoft)
  values (uid, cid, eid, mail, lower(upn)) returning * into d;
  return d;
end $$;

-- Cambios de estado. Solo admite estas claves; las demas se ignoran.
create function public.office_temp_actualiza(did uuid, cambios jsonb) returns public.dotaciones_office_temp
language plpgsql security definer set search_path = '' as $$
declare d public.dotaciones_office_temp;
begin
  update public.dotaciones_office_temp set
    microsoft_user_id = case when cambios ? 'microsoft_user_id' then (cambios ->> 'microsoft_user_id')::uuid else microsoft_user_id end,
    estado = case when cambios ? 'estado' then (cambios ->> 'estado')::public.office_temp_estado else estado end,
    fecha_baja = case when cambios ? 'fecha_baja' then (cambios ->> 'fecha_baja')::timestamptz else fecha_baja end,
    motivo_baja = case when cambios ? 'motivo_baja' then (cambios ->> 'motivo_baja')::public.office_temp_motivo_baja else motivo_baja end,
    pdf_generado = case when cambios ? 'pdf_generado' then (cambios ->> 'pdf_generado')::boolean else pdf_generado end,
    correo_enviado = case when cambios ? 'correo_enviado' then (cambios ->> 'correo_enviado')::boolean else correo_enviado end,
    intentos = case when cambios ? 'intentos' then (cambios ->> 'intentos')::int else intentos end,
    ultimo_error = case when cambios ? 'ultimo_error' then left(cambios ->> 'ultimo_error', 500) else ultimo_error end,
    updated_at = now()
  where id = did returning * into d;
  if not found then raise exception 'Dotacion no encontrada' using errcode = 'P0002'; end if;
  return d;
end $$;

-- Matriculas activas de cursos con Office que aun no tienen dotacion (alta automatica en el barrido).
create function public.office_temp_altas_nuevas() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select e.id from public.enrollments e join public.courses c on c.id = e.course_id
   where c.requiere_office_temp and e.status = 'active' and (c.ends_at is null or c.ends_at > now())
     and not exists (select 1 from public.dotaciones_office_temp d where d.enrollment_id = e.id)
     and not exists (select 1 from public.dotaciones_office_temp d where d.usuario_id = e.user_id and d.estado in ('pendiente', 'activa', 'error'))
   order by e.created_at limit 20;
$$;

-- Altas a medias para reintentar: error, activa sin correo o pendiente parada mas de 15 minutos.
create function public.office_temp_altas_pendientes() returns setof public.dotaciones_office_temp
language sql stable security definer set search_path = '' as $$
  select * from public.dotaciones_office_temp
   where estado = 'error' or (estado = 'activa' and not correo_enviado)
      or (estado = 'pendiente' and updated_at < now() - interval '15 minutes')
   order by updated_at limit 20;
$$;

-- Vigentes que ya deben borrarse: certificado emitido, curso cerrado o matricula terminada.
create function public.office_temp_para_baja() returns table (dotacion jsonb, motivo text)
language sql stable security definer set search_path = '' as $$
  select to_jsonb(d), case
           when exists (select 1 from public.certificates x where x.enrollment_id = d.enrollment_id and x.revoked_at is null) then 'certificado_emitido'
           when c.ends_at is not null and c.ends_at <= now() then 'curso_finalizado'
           when e.status = 'completed' then 'curso_finalizado'
           else 'baja_manual' end
    from public.dotaciones_office_temp d join public.courses c on c.id = d.curso_id join public.enrollments e on e.id = d.enrollment_id
   where d.estado in ('activa', 'error', 'pendiente')
     and (exists (select 1 from public.certificates x where x.enrollment_id = d.enrollment_id and x.revoked_at is null)
          or (c.ends_at is not null and c.ends_at <= now()) or e.status in ('completed', 'cancelled'))
   order by d.updated_at limit 50;
$$;

revoke all on function public.office_temp_matricula(uuid), public.office_temp_alumno(uuid), public.office_temp_vigente(uuid), public.office_temp_upn_usado(text),
  public.office_temp_crea(uuid, uuid, uuid, text, text), public.office_temp_actualiza(uuid, jsonb), public.office_temp_altas_nuevas(),
  public.office_temp_altas_pendientes(), public.office_temp_para_baja() from public, anon, authenticated;
grant execute on function public.office_temp_matricula(uuid), public.office_temp_alumno(uuid), public.office_temp_vigente(uuid), public.office_temp_upn_usado(text),
  public.office_temp_crea(uuid, uuid, uuid, text, text), public.office_temp_actualiza(uuid, jsonb), public.office_temp_altas_nuevas(),
  public.office_temp_altas_pendientes(), public.office_temp_para_baja() to service_role;
