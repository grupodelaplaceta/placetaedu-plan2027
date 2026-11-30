-- Aislamiento: se ejecuta tras instalar en el esquema propio.
create function pg_temp.exige(c boolean, m text) returns void language plpgsql as $$ begin if c is not true then raise exception 'FALLA: %', m; end if; end $$;
select pg_temp.exige(not has_schema_privilege('authenticated', 'placetaedu', 'usage'), 'las cuentas de otras apps no entran en el esquema');
select pg_temp.exige((select count(*) = 0 from pg_class c join pg_namespace n on n.oid = c.relnamespace, unnest(array['edu_user', 'edu_server']) r
  where n.nspname = 'public' and c.relkind in ('r', 'v', 'p') and has_table_privilege(r, c.oid, 'select, insert, update, delete')), 'los roles propios no acceden a tablas ajenas');
select pg_temp.exige((select count(*) = 0 from pg_class c join pg_namespace n on n.oid = c.relnamespace, unnest(array['anon', 'edu_server']) r
  where n.nspname = 'placetaedu' and c.relkind in ('r', 'v', 'p') and has_table_privilege(r, c.oid, 'select, insert, update, delete')), 'ni anon ni el servidor leen tablas');
select pg_temp.exige((select string_agg(p.proname, ',' order by p.proname) = 'jwt,pathways_public,role,uid,verify_certificate' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'placetaedu' and has_function_privilege('anon', p.oid, 'execute')), 'anon solo ejecuta las funciones publicas');
select pg_temp.exige((select string_agg(p.proname, ',' order by p.proname) = 'auth_account_context,auth_account_save,auth_google_login,auth_logout,auth_mfa_attempt,auth_mfa_start,auth_mfa_success,auth_placetaid_link,auth_placetaid_login,auth_selector_set,auth_session,auth_session_aal,claim_email_batch,email_mark,email_release,email_requeue_stuck,email_set_reminders,enqueue_inactivity_reminders,issue_certificate,jwt,postbeca_admin,postbeca_assign,postbeca_assigned_result,postbeca_auto_set,postbeca_auto_state,postbeca_claim,postbeca_cron_assign,postbeca_cron_list,postbeca_cron_result,postbeca_list,postbeca_update,role,uid'
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'placetaedu' and has_function_privilege('edu_server', p.oid, 'execute')), 'el servidor solo ejecuta sus funciones');
select pg_temp.exige(not pg_has_role('edu_server', 'service_role', 'member') and not pg_has_role('edu_user', 'authenticated', 'member'), 'sin herencia de roles de Supabase');
