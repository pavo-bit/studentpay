-- validate_4_webhook.sql — provider pipeline at the SQL layer.
-- Edge-function HTTP/HMAC behavior is reviewed in code (no provider
-- sandbox here); everything the DB owns is executed for real.
-- Transactional: rolled back at the end, re-runnable any time.

begin;
insert into auth.users (id, email) values
  ('11111111-1111-1111-1111-111111111111', 'a@test.local')
on conflict (id) do nothing;

do $$
declare
  v1 public.provider_events%rowtype;
  v2 public.provider_events%rowtype;
  v_cnt int;
  v_findings int;
begin
  -- W0-shape: ingest valid pending event (service_role equivalent:
  -- superuser bypasses RLS like the edge service_role does).
  v1 := public.ingest_provider_event(
    'demo_pay', 'evt-1', 'payment.created', 'REF-W1',
    'pending', 500, 'INR', now(), '{"ok":true}'::jsonb);
  if v1.status <> 'pending' or not v1.applied = false then
    raise exception 'V4 W0 shape off';
  end if;

  -- W7 duplicate delivery: same row, one stored event.
  v2 := public.ingest_provider_event(
    'demo_pay', 'evt-1', 'payment.created', 'REF-W1',
    'succeeded', 500, 'INR', now(), '{"ok":true}'::jsonb);
  if v2.id <> v1.id then
    raise exception 'V4 W7 replay returned different row';
  end if;
  select count(*) into v_cnt from public.provider_events
   where provider = 'demo_pay' and event_id = 'evt-1';
  if v_cnt <> 1 then raise exception 'V4 W7 rows=%', v_cnt; end if;

  -- Forward merge: a later terminal delivery for the same reference
  -- promotes pending rows.
  perform public.ingest_provider_event(
    'demo_pay', 'evt-2', 'payment.succeeded', 'REF-W1',
    'succeeded', 500, 'INR', now(), '{}'::jsonb);
  if (select status from public.provider_events
      where provider = 'demo_pay' and event_id = 'evt-1') <> 'succeeded' then
    raise exception 'V4 forward merge failed';
  end if;

  -- Unknown stays unknown: explicit unknown ingests, terminal does not move it.
  -- (Bad statuses are rejected outright — tested in isolation below.)
  raise notice 'V4 merge tests ok';
end $$;

do $$
begin
  begin
    perform public.ingest_provider_event(
      'demo_pay', 'evt-3', 'payment.mystery', 'REF-W3',
      'weird-status', 10, 'INR', now(), '{}'::jsonb);
    raise exception 'V4 ERROR: bad status accepted (should have raised)';
  exception when sqlstate '22003' then
    raise notice 'V4 bad-status rejected ok';
  end;
end $$;

do $$
declare
  v_cnt int;
begin
  -- Unknown stays unknown: explicit unknown ingests, terminal does not move it.
  perform public.ingest_provider_event(
    'demo_pay', 'evt-4', 'payment.mystery', 'REF-W4',
    'unknown', null, null, now(), '{}'::jsonb);
  perform public.ingest_provider_event(
    'demo_pay', 'evt-5', 'payment.succeeded', 'REF-W4',
    'succeeded', 10, 'INR', now(), '{}'::jsonb);
  -- evt-4 must still read unknown (only pending rows merge forward).
  if (select status from public.provider_events
      where provider = 'demo_pay' and event_id = 'evt-4') <> 'unknown' then
    raise exception 'V4 unknown was promoted';
  end if;
  raise notice 'V4 unknown-stable ok';

  -- Reconcile P1: succeeded provider event with no ledger row → finding.
  -- Must run as a user to satisfy the auth.uid() gate; use USER_A.
  perform local_become('11111111-1111-1111-1111-111111111111');
  select count(*) into v_cnt
    from public.reconcile_provider_ledger() as finding
   where finding->>'check' = 'provider_success_without_ledger';
  perform local_logout();
  if v_cnt < 1 then
    raise exception 'V4 reconcile P1 found nothing';
  end if;
  raise notice 'V4 reconcile P1 ok (% findings)', v_cnt;
  perform set_config('app.v4_tblock', 'done', false);
end $$;

select current_setting('app.v4_tblock', true) as v4_tblock;
rollback;
