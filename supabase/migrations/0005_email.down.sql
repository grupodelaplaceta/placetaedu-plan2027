-- Reversion de 0005_email.sql. DESTRUCTIVA (se pierde la cola de correos): copia previa y aprobacion humana (Art. 59).
drop policy if exists center_logos_delete on storage.objects;
drop policy if exists center_logos_update on storage.objects;
drop policy if exists center_logos_insert on storage.objects;
drop policy if exists center_logos_select on storage.objects;
drop trigger if exists certificate_email on public.certificates;
drop trigger if exists module_grade_email on public.module_grades;
drop trigger if exists activity_module_grade on public.activity_progress;
drop trigger if exists activity_touch on public.activity_progress;
drop function if exists public.email_set_reminders(uuid, boolean), public.email_release(uuid, timestamptz), public.email_mark(uuid, text, text),
  public.email_requeue_stuck(), public.claim_email_batch(int, int, int), public.enqueue_inactivity_reminders(int, int), public.on_certificate(),
  public.issue_certificate(uuid), public.on_module_grade(), public.set_module_grade(uuid, uuid, numeric, text), public.auto_module_grade(),
  public.touch_activity(), public.queue_email(uuid, text, smallint, jsonb, text);
-- course_grade vuelve a la definicion de 0002 y staff_cisco_update a la de 0003: reaplicarlas tras esta reversion.
drop function if exists public.grade_of(uuid);
drop table if exists public.email_outbox, public.module_grades;
alter table public.certificates drop column if exists final_score, drop column if exists min_score, drop column if exists modality, drop column if exists center_name, drop column if exists center_logo_path;
alter table public.enrollments drop column if exists last_activity_at, drop column if exists reminders_sent, drop column if exists last_reminder_at;
alter table public.groups drop column if exists center_logo_path;
alter table public.courses drop column if exists grading_mode;
alter table public.profiles drop column if exists email_reminders;
