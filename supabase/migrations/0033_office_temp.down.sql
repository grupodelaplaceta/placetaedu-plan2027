-- Reversion de 0033_office_temp.sql. Antes, dar de baja en Microsoft las cuentas vigentes (node scripts/office-temp.mjs barrido
-- o baja): al borrar la tabla se pierde la relacion entre persona y cuenta @edu.laplaceta.org.
drop function if exists public.office_temp_para_baja(), public.office_temp_altas_pendientes(), public.office_temp_altas_nuevas(),
  public.office_temp_actualiza(uuid, jsonb), public.office_temp_crea(uuid, uuid, uuid, text, text), public.office_temp_upn_usado(text),
  public.office_temp_vigente(uuid), public.office_temp_alumno(uuid), public.office_temp_matricula(uuid);
drop table if exists public.dotaciones_office_temp;
drop type if exists public.office_temp_motivo_baja;
drop type if exists public.office_temp_estado;
alter table public.courses drop column if exists ends_at, drop column if exists requiere_office_temp;
