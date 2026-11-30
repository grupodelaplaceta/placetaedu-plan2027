-- Reversion de 0024. Elimina de la cola los correos de avisos.
drop policy notifications_delete_own on public.notifications;
revoke delete on public.notifications from authenticated;
drop trigger notification_email on public.notifications;
drop function public.on_notification();
delete from public.email_outbox where template = 'aviso';
drop index public.email_outbox_avisos;
alter table public.email_outbox drop constraint email_outbox_template_check;
alter table public.email_outbox add constraint email_outbox_template_check check (template in ('recordatorio', 'certificado', 'cisco_alta', 'notas_modulo'));
