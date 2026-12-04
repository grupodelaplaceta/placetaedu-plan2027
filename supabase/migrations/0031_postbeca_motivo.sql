-- PlacetaEDU · PostBeca: dice por que una matricula no entra en los pagos (antes solo «No hay nada que hacer»).
-- ESTADO: propuesta pendiente de aprobacion humana (DEVAI, ADR 0008). Solo lectura: no cambia datos ni permisos de tablas.
-- Reversion: 0031_postbeca_motivo.down.sql.
create function public.postbeca_motivo(hash text, eid uuid) returns text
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
  if a.user_id = e.user_id then return 'Esta matrícula es de quien activó los pagos, y quien los gestiona no puede cobrarlos. Prueba con otra cuenta o activa los pagos desde otra cuenta administradora.'; end if;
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
revoke all on function public.postbeca_motivo(text, uuid) from public, anon, authenticated;
grant execute on function public.postbeca_motivo(text, uuid) to service_role;
