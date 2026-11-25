-- Reversion de 0003_admin.sql. DESTRUCTIVA: se pierde la auditoria; exportar antes (Art. 59) y pedir aprobacion humana.
drop policy if exists suspended_answers on public.exam_answers;
drop policy if exists suspended_attempts on public.exam_attempts;
drop policy if exists suspended_progress on public.activity_progress;
drop policy if exists suspended_enrollments on public.enrollments;
drop policy if exists events_select_admin on public.exam_events;
drop policy if exists attempts_select_admin on public.exam_attempts;
drop policy if exists certificates_select_admin on public.certificates;
drop policy if exists donations_select_admin on public.donations;
drop policy if exists groups_select_admin on public.groups;
drop policy if exists roles_select_admin on public.user_roles;
drop policy if exists settings_select_admin on public.app_settings;
drop policy if exists audit_select_admin on public.audit_log;
drop view if exists public.admin_stats;
drop function if exists public.admin_set_setting(text, jsonb), public.admin_broadcast(text, text, uuid, uuid),
  public.admin_revoke_certificate(uuid, text), public.admin_review_attempt(uuid, public.review_status),
  public.admin_mark_donation(uuid, public.payment_status), public.admin_cancel_enrollment(uuid, text),
  public.admin_update_group(uuid, int, int, timestamptz), public.admin_set_course_status(uuid, public.publish_status),
  public.admin_set_user_status(uuid, text, text), public.admin_revoke_role(uuid, public.app_role), public.admin_grant_role(uuid, public.app_role);
-- staff_cisco_update vuelve a su definicion de 0002 y verify_certificate a la de 0001: reaplicarlas tras esta reversion.
drop function if exists public.write_audit(text, text, text, jsonb), public.require_admin(), public.is_active_user();
drop table if exists public.app_settings, public.audit_log;
drop function if exists public.audit_immutable();
alter table public.certificates drop column if exists revoked_at, drop column if exists revoked_reason;
alter table public.profiles drop column if exists status, drop column if exists suspended_reason;
