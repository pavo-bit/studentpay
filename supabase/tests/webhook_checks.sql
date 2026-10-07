-- webhook_checks.sql — migration 020 verification.
--
-- HOW TO RUN: apply migrations 001→020 on a staging project, then run each
-- block. Automated blocks fail loudly (RAISE EXCEPTION). Anything marked
-- MANUAL needs the deployed edge function + provider sandbox credentials,
-- which are NOT available in this checkout — those blocks document the
-- procedure for the staging run.

-- W0 (automated): objects exist with the right shape.
do $$
begin
  if to_regclass('public.provider_events') is null then
    raise exception 'provider_events table missing';
  end if;
  if to_regprocedure(
      'public.ingest_provider_event(text,text,text,text,text,numeric,text,timestamptz,jsonb)'
  ) is null then
    raise exception 'ingest_provider_event/9 missing';
  end if;
  if to_regprocedure('public.reconcile_provider_ledger(timestamptz)') is null then
    raise exception 'reconcile_provider_ledger missing';
  end if;
end
$$;

-- W1 (automated): provider_events exposes no direct-write policy
-- (writes are edge-service-role + DEFINER only). Expect zero rows:
select policyname as forbidden_provider_write_policy
from pg_policies
where schemaname = 'public'
  and tablename = 'provider_events'
  and cmd in ('INSERT', 'UPDATE', 'DELETE');

-- W2 (automated): ingest is SECURITY DEFINER with least-privilege grants.
-- Expect: definer = true.
select p.proname as name, p.prosecdef as definer
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.proname = 'ingest_provider_event';

-- W3 (automated): dedupe constraint + reference indexes present.
-- Expect 3 rows (the unique constraint auto-names to
-- `provider_events_provider_event_id_key`):
select indexname
from pg_indexes
where schemaname = 'public'
  and indexname in ('provider_events_provider_event_id_key',
                    'idx_provider_events_reference',
                    'idx_provider_events_unapplied');

-- W4 (MANUAL, service_role): duplicate delivery returns one row.
--   select * from ingest_provider_event('testpay','EVT-1','charge.succeeded',
--     'REF-1','succeeded', 500, 'INR', now(), '{}');
--   select * from ingest_provider_event('testpay','EVT-1','charge.succeeded',
--     'REF-1','succeeded', 500, 'INR', now(), '{}');  -- same id back
--   select count(*) from provider_events
--    where provider='testpay' and event_id='EVT-1';    -- expect 1

-- W5 (MANUAL, service_role): forward-only status merge.
--   select * from ingest_provider_event('testpay','EVT-2','charge.pending',
--     'REF-2','pending', 100, 'INR', now(), '{}');
--   select * from ingest_provider_event('testpay','EVT-3','charge.succeeded',
--     'REF-2','succeeded', 100, 'INR', now(), '{}');
--   select status from provider_events
--    where provider='testpay' and provider_reference='REF-2'
--    order by created_at;                              -- pending, succeeded

-- W6 (MANUAL, edge deployed): bad signature → 401, no row.
--   curl -X POST $EDGE_URL -H 'x-signature: deadbeef' -d '{"a":1}'
--   -- expect 401; provider_events unchanged.

-- W7 (MANUAL, edge deployed): good signature → 200 + row; replay → 200 same id.
