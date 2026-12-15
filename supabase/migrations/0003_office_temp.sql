-- PlacetaEDU · dotaciones temporales de Microsoft 365 (edu.laplaceta.org) para cursos de Office.
-- ESTADO: propuesta sin ejecutar en PostgreSQL (No verificado). Reversion: 0003_office_temp.down.sql.
-- Solo escribe el servidor (service_role). El estudiante puede leer sus propias dotaciones, nunca la contrasena
-- (no se guarda en ningun sitio). Detalle en docs/OFFICE-TEMP.md.

alter table public.courses
  add column requiere_office_temp boolean not null default false,  -- curso de Office: da cuenta temporal
  add column ends_at timestamptz;                                    -- cierre del curso (red de seguridad diaria)

create type public.office_temp_estado as enum ('pendiente', 'activa', 'borrada', 'error');
create type public.office_temp_motivo_baja as enum ('certificado_emitido', 'curso_finalizado', 'baja_manual', 'caducidad');

create table public.dotaciones_office_temp (
  id uuid primary key default gen_random_uuid(),
  usuario_id uuid not null references auth.users (id) on delete restrict,   -- no se pierde la traza si hay cuenta viva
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
-- Una sola dotacion vigente por estudiante (para este u otro curso). La base de datos lo garantiza
-- aunque lleguen dos altas a la vez; 'error' cuenta como vigente hasta que se resuelva.
create unique index dotaciones_office_temp_una_vigente
  on public.dotaciones_office_temp (usuario_id) where estado in ('pendiente', 'activa', 'error');
create index on public.dotaciones_office_temp (curso_id, estado);
create index on public.dotaciones_office_temp (enrollment_id);

revoke all on public.dotaciones_office_temp from anon, authenticated;
grant select (id, curso_id, upn_microsoft, estado, fecha_alta, fecha_baja, motivo_baja)
  on public.dotaciones_office_temp to authenticated;
alter table public.dotaciones_office_temp enable row level security;
create policy dotaciones_office_temp_select_own on public.dotaciones_office_temp
  for select to authenticated using (usuario_id = auth.uid());
-- Sin politicas de insert, update ni delete: solo el servidor con service_role.
