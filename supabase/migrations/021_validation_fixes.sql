-- 021_validation_fixes.sql — defects proven by local validation harness.
--
-- Additive and re-runnable. No history rewritten, no data touched.
--
-- D1. mark_request_paid could never succeed: trg_guard_payreq rejects ANY
--     transition to 'paid', including the one from the RPC itself (the RPC
--     never set app.bypass_row_guard, unlike every other guarded writer).
--     Fix follows the established pattern: the RPC raises the bypass flag
--     for its own audited write only.
-- D2. reconcile_provider_ledger P2 filtered on payment_method = 'provider',
--     but the payment_method enum has no such label, so the check raised
--     `invalid input value for enum` instead of reporting. (Adding an enum
--     label is intentionally NOT done here: ALTER TYPE ... ADD VALUE cannot
--     run inside Supabase's transactional migrations.) P2 now links ledger
--     rows to provider events by reference: a row with a matching event
--     but no SUCCEEDED event is flagged — no enum dependency.

-- D1: bypass-guarded mark_request_paid.
create or replace function public.mark_request_paid(
  p_request_id uuid
) returns public.payment_requests
language plpgsql security definer
set search_path = public
as $$
declare
  v_uid uuid;
  v_req public.payment_requests%rowtype;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  select * into v_req from public.payment_requests
   where id = p_request_id for update;
  if not found then
    raise exception 'Request not found' using errcode = 'P0002';
  end if;
  if v_req.recipient_id is distinct from v_uid then
    raise exception 'Only the recipient confirms payment' using errcode = '42501';
  end if;
  if v_req.status <> 'pending' then
    -- Idempotent replay: already-paid returns the row, no rewrite.
    if v_req.status = 'paid' then return v_req; end if;
    raise exception 'Request is not pending' using errcode = '22000';
  end if;
  perform set_config('app.bypass_row_guard', 'on', true);
  update public.payment_requests
     set status = 'paid', updated_at = now()
   where id = p_request_id returning * into v_req;
  perform set_config('app.bypass_row_guard', 'off', true);
  return v_req;
end;
$$;
revoke all on function public.mark_request_paid(uuid) from public;
grant execute on function public.mark_request_paid(uuid) to authenticated;

-- D2: P2 rewritten — provider-linked ledger rows with no SUCCEEDED event.
-- (Full function body restated; P1/P3 unchanged.)
create or replace function public.reconcile_provider_ledger(
  p_since timestamptz default now() - interval '90 days'
) returns setof jsonb
language plpgsql security invoker stable
set search_path = public
as $$
declare
  v_uid uuid;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;

  -- P1: succeeded provider event with no matching ledger row.
  return query
    select jsonb_build_object('check', 'provider_success_without_ledger',
      'entity', 'provider_events', 'entity_id', pe.id::text,
      'detail', 'provider ' || pe.provider || ' reports ' ||
                pe.provider_reference || ' succeeded with no ledger row')
    from public.provider_events pe
    where pe.status = 'succeeded'
      and pe.created_at >= p_since
      and not exists (
        select 1 from public.transactions t
        where t.user_id = v_uid
          and (t.reference_id = pe.provider_reference
               or t.idempotency_key = pe.provider_reference));

  -- P2 (fixed): ledger row linked to a provider event (by reference) where
  -- the provider never confirmed success. No payment_method dependency.
  return query
    select jsonb_build_object('check', 'ledger_without_provider_confirm',
      'entity', 'transactions', 'entity_id', t.id::text,
      'detail', 'ledger ' || t.reference_id || ' has no succeeded event')
    from public.transactions t
    where t.user_id = v_uid
      and t.created_at >= p_since
      and exists (
        select 1 from public.provider_events pe
        where pe.provider_reference in (t.reference_id, t.idempotency_key))
      and not exists (
        select 1 from public.provider_events pe
        where pe.provider_reference in (t.reference_id, t.idempotency_key)
          and pe.status = 'succeeded');

  -- P3: amount disagreement between provider event and ledger row.
  return query
    select jsonb_build_object('check', 'provider_ledger_amount_mismatch',
      'entity', 'transactions', 'entity_id', t.id::text,
      'detail', 'ledger=' || t.amount::text ||
                ' provider=' || pe.amount::text)
    from public.transactions t
    join public.provider_events pe
      on pe.provider_reference in (t.reference_id, t.idempotency_key)
    where t.user_id = v_uid
      and t.created_at >= p_since
      and pe.status = 'succeeded'
      and pe.amount is not null
      and abs(t.amount - pe.amount) > 0.01;
  return;
end;
$$;
revoke all on function public.reconcile_provider_ledger(timestamptz) from public;
grant execute on function public.reconcile_provider_ledger(timestamptz) to authenticated;
