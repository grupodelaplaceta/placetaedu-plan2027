-- Reversion de 0003_office_temp.sql. DESTRUCTIVA: copia previa y aprobacion humana (Art. 59).
-- Antes de ejecutarla, confirmar que no queda ninguna dotacion en estado pendiente, activa o error:
-- las cuentas de Microsoft 365 asociadas quedarian sin control.
drop table if exists public.dotaciones_office_temp;
drop type if exists public.office_temp_motivo_baja, public.office_temp_estado;
alter table public.courses drop column if exists ends_at, drop column if exists requiere_office_temp;
