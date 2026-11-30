-- GENERADO por scripts/gen-compartida.mjs. No editar a mano.
-- Actualizacion 0024 (avisos por correo) del esquema "placetaedu". ESTADO: propuesta. Todo o nada.
begin;
do $$ begin
  if to_regclass('placetaedu.postbeca_sync') is null then raise exception 'Falta la instalacion o la actualizacion anterior'; end if;
  if to_regclass('placetaedu.email_outbox_avisos') is not null then raise exception 'La actualizacion 0024 ya esta aplicada'; end if;
end $$;
set local search_path = placetaedu, extensions;
-- PlacetaEDU · cada aviso del campus se envia tambien por correo, y cada persona puede quitar avisos de su historial.
-- Cambia permisos: concede borrar SOLO los avisos propios. ESTADO: propuesta, pendiente de aprobacion humana.
-- Reversion: 0024_avisos_correo.down.sql.
alter table placetaedu.email_outbox drop constraint email_outbox_template_check;
alter table placetaedu.email_outbox add constraint email_outbox_template_check check (template in ('recordatorio', 'certificado', 'cisco_alta', 'notas_modulo', 'aviso'));
create index email_outbox_avisos on placetaedu.email_outbox (user_id) where template = 'aviso';

-- El alta Cisco confirmada ya tiene su propio correo. Los avisos anteriores a esta actualizacion no se envian.
create function placetaedu.on_notification() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.kind::text <> 'cisco_enrolled' then
    perform placetaedu.queue_email(new.user_id, 'aviso', 2::smallint, jsonb_build_object('titulo', new.title, 'texto', new.body), 'aviso:' || new.id);
  end if;
  return new;
end $$;
revoke all on function placetaedu.on_notification() from public, anon, edu_user;
create trigger notification_email after insert on placetaedu.notifications for each row execute function placetaedu.on_notification();

grant delete on placetaedu.notifications to edu_user;
create policy notifications_delete_own on placetaedu.notifications for delete to edu_user using (user_id = placetaedu.uid());

commit;
