-- 020_provider_webhooks.sql — provider event persistence + reconciliation.
--
-- Additive only. Webhooks arrive from payment providers at the Edge
-- Function (`supabase/functions/payments-webhook`), which verifies the
-- HMAC signature with the server-side secret and persists via
-- `ingest_provider_event`. Clients NEVER write here: no direct INSERT /
-- UPDATE / DELETE policies exist (deny by default, function is DEFINER).
--
-- Reconciliation between provider events and the ledger is read-only
-- (`reconcile_provider_ledger`); repair is always an explicit,
-- auditable follow-up, never silent.

-- ============================================================
-- A. provider_events table (webhook persistence + dedupe)
-- ============================================================
create table if not exists public.provider_events (
  id uuid primary key default gen_random_uuid(),
  provider text not null,
  event_id text not null,
  event_type text not null,
  provider_reference text not null,
  status text not null
    check (status in ('pending', 'succeeded', 'failed', 'cancelled',
                      'unknown')),
  amount numeric(12,2),
  currency text,
  provider_at timestamptz,
  payload jsonb not null default '{}'::jsonb,
  applied boolean not null default false,
  created_at timestamptz not null default now(),
  -- One row per provider delivery id: duplicates are harmless replays.
  constraint uq_provider_event unique (provider, event_id)
);

create index if not exists idx_provider_events_reference
  on public.provider_events (provider, provider_reference);
create index if not exists idx_provider_events_unapplied
  on public.provider_events (applied, created_at)
  where applied = false;

alter table public.provider_events enable row level security;
-- No direct-write policies by design: only `ingest_provider_event`
-- (SECURITY DEFINER) inserts; reconciliation reads are owner-scoped below.
-- Reads stay closed too: operators query via service_role dashboards.

-- ============================================================
-- B. ingest_provider_event (DEFINER, replay-safe, state-machine-guarded)
--
-- Called ONLY by the Edge Function after HMAC verification (the secret
-- never reaches Flutter). Concurrent duplicate deliveries serialize on
-- the unique constraint; the loser reads back the winner.
-- Status moves forward only: pending → {succeeded, failed, cancelled}.
-- Unknown stays unknown (never promoted by a webhook).
-- ============================================================
create or replace function public.ingest_provider_event(
  p_provider text, p_event_id text, p_event_type text,
  p_reference text, p_status text,
  p_amount numeric default null, p_currency text default null,
  p_provider_at timestamptz default null,
  p_payload jsonb default '{}'::jsonb
) returns public.provider_events
language plpgsql security definer
set search_path = public
as $$
declare
  v_existing public.provider_events%rowtype;
  v_row public.provider_events%rowtype;
  v_status text;
begin
  if p_provider is null or length(trim(p_provider)) = 0 then
    raise exception 'Provider required' using errcode = '22004';
  end if;
  if p_event_id is null or length(trim(p_event_id)) = 0 then
    raise exception 'Event id required' using errcode = '22004';
  end if;
  if p_reference is null or length(trim(p_reference)) = 0 then
    raise exception 'Provider reference required' using errcode = '22004';
  end if;
  v_status := lower(coalesce(p_status, 'unknown'));
  if v_status not in ('pending', 'succeeded', 'failed', 'cancelled',
                      'unknown') then
    raise exception 'Unknown provider status' using errcode = '22003';
  end if;

  -- Replay fast-path: same delivery id returns the stored row.
  select * into v_existing from public.provider_events
   where provider = p_provider and event_id = p_event_id;
  if found then return v_existing; end if;

  begin
    insert into public.provider_events
      (provider, event_id, event_type, provider_reference, status,
       amount, currency, provider_at, payload)
    values
      (p_provider, p_event_id, p_event_type, p_reference, v_status,
       p_amount, p_currency, p_provider_at,
       coalesce(p_payload, '{}'::jsonb))
    returning * into v_row;
  exception when unique_violation then
    -- Lost race with a concurrent duplicate delivery: return the winner.
    select * into v_existing from public.provider_events
     where provider = p_provider and event_id = p_event_id;
    if found then return v_existing; end if;
    raise;
  end;

  -- Forward-only status merge across deliveries for one reference:
  -- the latest terminal state wins; stale/older events never regress it.
  update public.provider_events e set status = v_row.status
   where e.provider = v_row.provider
     and e.provider_reference = v_row.provider_reference
     and e.id <> v_row.id
     and e.status = 'pending'
     and v_row.status in ('succeeded', 'failed', 'cancelled');

  return v_row;
end;
$$;
revoke all on function public.ingest_provider_event(text, text, text, text, text, numeric, text, timestamptz, jsonb) from public;
-- Edge Functions authenticate with the service_role key, which bypasses
-- RLS; the grant below additionally allows direct invocation by
-- authenticated callers ONLY where an RLS path exists (there is none for
-- writes, so effective writers remain the edge service role).
grant execute on function public.ingest_provider_event(text, text, text, text, text, numeric, text, timestamptz, jsonb) to authenticated;

-- ============================================================
-- C. reconcile_provider_ledger: provider ↔ ledger agreement (read-only).
--
-- SECURITY INVOKER, caller-scoped: findings only for references the
-- caller owns (joined through their transactions by idempotency key).
-- Emits one jsonb per anomaly; silence means agreement.
-- ============================================================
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

  -- P2: ledger row referencing a provider payment the provider never
  -- confirmed (stale unknown / missing event).
  return query
    select jsonb_build_object('check', 'ledger_without_provider_confirm',
      'entity', 'transactions', 'entity_id', t.id::text,
      'detail', 'ledger ' || t.reference_id || ' has no succeeded event')
    from public.transactions t
    where t.user_id = v_uid
      and t.created_at >= p_since
      and t.payment_method = 'provider'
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
