-- Post-deploy verification of migration 021 (run as a privileged role).
-- Same statements the operator runbook uses; validated locally.
select pg_get_functiondef('public.mark_request_paid(uuid)'::regprocedure)
  like '%app.bypass_row_guard%' as d1_fix_present,
  pg_get_functiondef('public.reconcile_provider_ledger(timestamptz)'::regprocedure)
  not like '%payment_method = ''provider''%' as d2_fix_present;
select proname, prosecdef from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and proname in ('mark_request_paid', 'reconcile_provider_ledger');
select 'POST_DEPLOY_CHECK_DONE' as done;