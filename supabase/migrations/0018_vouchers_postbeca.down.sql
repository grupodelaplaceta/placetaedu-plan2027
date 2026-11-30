-- Reversion de 0018. Se pierden los vouchers.
drop trigger voucher_actividad on public.activity_progress;
drop trigger voucher_examen on public.exam_attempts;
drop trigger voucher_cisco on public.cisco_passed;
drop trigger voucher_fondo on public.course_funds;
drop trigger voucher_reclamo on public.placetaid_links;
drop trigger voucher_vigente on public.postbeca_assigned;
drop function public.voucher_check(uuid), public.on_voucher_progress(), public.on_voucher_claim(), public.on_voucher_guard(), public.my_vouchers(), public.admin_vouchers();
drop table public.postbeca_vouchers;
