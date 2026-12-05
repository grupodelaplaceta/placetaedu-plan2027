-- PlacetaEDU · PostBeca para todas las personas matriculadas, tambien administradoras.
-- ESTADO: propuesta pendiente de aprobacion humana (DEVAI, ADR 0008). Requiere 0031.
-- Antes se saltaban las matriculas de la cuenta que activo los pagos. Ahora cobran todas; solo queda el limite del banco:
-- quien firma ante Placeta One (RESPONSABLE_DIP) no puede ser beneficiario (api/postbecas.mjs). El cobro manual no cambia.
-- Reversion: 0032_pagos_para_todos.down.sql.
create or replace function public.postbeca_work(solo uuid, solo_eid uuid) returns table (enrollment_id uuid, user_id uuid, dip text, iban_enc text, fondo uuid, maximo numeric, ganado numeric, completo boolean, abandono boolean, compartido boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.user_id, l.dip, public.postbeca_iban(e.id), coalesce(s.fondo, f.fondo), public.postbeca_total(c.id), coalesce(public.postbeca_earned(e.id), 0),
         m.total > 0 and m.aprobados = m.total, e.status = 'cancelled',
         exists (select 1 from public.course_funds o where o.fondo = f.fondo and o.course_id <> c.id)
    from public.postbeca_cron_actor() a
    cross join public.enrollments e join public.courses c on c.id = e.course_id join public.course_funds f on f.course_id = c.id
    join public.profiles p on p.id = e.user_id join public.placetaid_links l on l.user_id = e.user_id
    left join public.bank_accounts b on b.user_id = e.user_id left join public.postbeca_sync s on s.enrollment_id = e.id
    cross join lateral public.module_progress(e.id) m
   where (solo is null or e.user_id = solo) and (solo_eid is null or e.id = solo_eid)
     and (
       (e.status in ('active', 'completed') and p.status = 'active' and public.postbeca_iban(e.id) is not null
         and not exists (select 1 from public.postbeca_vouchers v where v.enrollment_id = e.id and v.claimed_at is null and v.expires_at <= now())
         and (solo_eid is not null or s.enrollment_id is null or s.estado <> 'ok' or s.maximo <> public.postbeca_total(c.id)
              or s.ganado <> coalesce(public.postbeca_earned(e.id), 0) or s.programado > 0))
       or (e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja'
         and coalesce(e.last_activity_at, e.created_at) < now() - interval '60 days'))
     -- Tras un intento reciente sin cambios no se insiste desde el navegador.
     and (solo is null or s.enrollment_id is null or s.updated_at = s.reservada_at or s.updated_at < now() - interval '60 seconds'
          or s.ganado <> coalesce(public.postbeca_earned(e.id), 0))
   order by s.updated_at nulls first, e.id limit 100;
$$;

create or replace function public.postbeca_motivo(hash text, eid uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
declare e record; a record; f public.course_funds; s public.postbeca_sync;
begin
  perform public.postbeca_admin(hash);
  select en.id, en.user_id, en.status, en.course_id, c.title, c.audience, c.convocatoria_de, p.status as perfil into e
    from public.enrollments en join public.courses c on c.id = en.course_id join public.profiles p on p.id = en.user_id where en.id = eid;
  if not found then return 'La matrícula no existe.'; end if;
  select * into a from public.postbeca_cron_actor() limit 1;
  if not found then
    if exists (select 1 from public.postbeca_auto) then return 'Los pagos se activaron con una cuenta que ya no es administradora activa: desactívalos y vuelve a activarlos.'; end if;
    return 'Los pagos automáticos están desactivados: actívalos arriba («Activar pagos»).';
  end if;
  select * into f from public.course_funds where course_id = e.course_id;
  if not found then
    if e.convocatoria_de is not null and exists (select 1 from public.course_funds where course_id = e.convocatoria_de) then
      return 'El fondo está puesto en el curso base, no en esta convocatoria («' || e.title || '»): asígnalo a la convocatoria en Convocatorias o Cursos.'; end if;
    return 'El curso «' || e.title || '» no tiene fondo de PostBeca asignado.';
  end if;
  if exists (select 1 from public.course_funds o where o.fondo = f.fondo and o.course_id <> e.course_id) then
    return 'El fondo está asignado también a otro curso: cada curso (o convocatoria) necesita su propio fondo.'; end if;
  if not exists (select 1 from public.placetaid_links l where l.user_id = e.user_id) then return 'La persona no tiene PlacetaID vinculado.'; end if;
  if e.perfil <> 'active' then return 'La cuenta de la persona no está activa.'; end if;
  if e.status not in ('active', 'completed') then
    select * into s from public.postbeca_sync where enrollment_id = eid;
    if e.status = 'cancelled' and s.fondo is not null and s.estado <> 'baja' then return 'Matrícula cancelada: la baja en el fondo se hace a los 60 días sin actividad.'; end if;
    return 'La matrícula no está activa.';
  end if;
  if public.postbeca_iban(eid) is null then
    if e.audience = 'placeta_joven' then return 'Curso de Placeta Joven: la persona debe elegir su cuenta Joven en «PlacetaID y PostBeca».'; end if;
    return 'La persona no ha elegido cuenta de Placeta One en «PlacetaID y PostBeca».';
  end if;
  if exists (select 1 from public.postbeca_vouchers v where v.enrollment_id = eid and v.claimed_at is null and v.expires_at <= now()) then
    return 'El voucher de 30 días caducó sin vincular PlacetaID: esta matrícula ya no cobra.'; end if;
  return null;   -- deberia entrar: el problema esta en Placeta One (se vera al sincronizar)
end $$;

-- Marca de version (la base compartida la usa para saber si 0032 esta aplicada).
create function public.postbeca_pagos_para_todos() returns boolean language sql immutable as $$ select true $$;
revoke all on function public.postbeca_pagos_para_todos() from public, anon, authenticated;
grant execute on function public.postbeca_pagos_para_todos() to service_role;
