-- 019_audit_reconcile.sql — audit trail, reconciliation + request settlement.
--
-- Additive only: does not touch 001–018 objects except to ADD triggers and
-- new RPCs. Re-runnable (IF NOT EXISTS / DROP IF EXISTS / OR REPLACE).
--
-- Contents:
--  A. audit_events table: immutable, owner-readable, RPC/trigger-written.
--     No direct INSERT/UPDATE/DELETE policies → clients cannot forge or
--     rewrite history; SECURITY DEFINER triggers record every mutation.
--  B. mark_request_paid RPC: recipient-confirmed settlement of a request.
--  C. reconcile_ledger RPC: read-only integrity findings for the caller.

-- ============================================================
-- A. Audit trail
-- ============================================================
create table if not exists public.audit_events (
  id uuid primary key default gen_random_uuid(),
  actor_id uuid not null,
  operation text not null,
  entity text not null,
  entity_id text not null,
  from_state text,
  to_state text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  -- No secrets ever land here: amounts + references only.
  check (operation <> ''),
  check (entity <> ''),
  check (entity_id <> '')
);

create index if not exists idx_audit_actor_time
  on public.audit_events (actor_id, created_at desc);
create index if not exists idx_audit_entity
  on public.audit_events (entity, entity_id);

alter table public.audit_events enable row level security;

-- Owner reads own trail. Deliberately NO insert/update/delete policies:
-- only SECURITY DEFINER triggers/RPCs (function owner bypasses RLS) write.
drop policy if exists p_audit_select on public.audit_events;
create policy p_audit_select on public.audit_events
  for select using (auth.uid() = actor_id);

-- Generic transition recorder. Runs SECURITY DEFINER so the insert
-- bypasses RLS; clients can neither forge rows nor silence the trigger.
create or replace function public.audit_transition()
returns trigger
language plpgsql security definer
set search_path = public
as $$
declare
  v_actor uuid;
  v_entity text;
  v_eid text;
  v_from text;
  v_to text;
  v_meta jsonb := '{}'::jsonb;
begin
  v_entity := TG_ARGV[0];
  if (TG_OP = 'DELETE') then
    v_eid := coalesce((to_jsonb(old)->>'id'), 'unknown');
    v_actor := coalesce((to_jsonb(old)->>'user_id')::uuid,
                        (to_jsonb(old)->>'requester_id')::uuid,
                        auth.uid());
    v_from := coalesce(to_jsonb(old)->>'status', 'present');
    v_to := 'deleted';
  else
    v_eid := coalesce((to_jsonb(new)->>'id'), 'unknown');
    v_actor := coalesce((to_jsonb(new)->>'user_id')::uuid,
                        (to_jsonb(new)->>'requester_id')::uuid,
                        (to_jsonb(new)->>'creditor_id')::uuid,
                        auth.uid());
    v_from := case when TG_OP = 'INSERT' then null
                   else to_jsonb(old)->>'status' end;
    v_to := to_jsonb(new)->>'status';
  end if;
  -- Amount/reference context only — never tokens, phones, or secrets.
  v_meta := jsonb_build_object(
    'amount', coalesce(to_jsonb(new)->>'amount', to_jsonb(old)->>'amount'),
    'reference', coalesce(to_jsonb(new)->>'reference_id',
                          to_jsonb(new)->>'idempotency_key',
                          to_jsonb(old)->>'reference_id'));
  insert into public.audit_events
    (actor_id, operation, entity, entity_id, from_state, to_state, metadata)
  values (
    coalesce(v_actor, auth.uid()),
    lower(TG_OP) || '_' || v_entity,
    v_entity, v_eid, v_from, v_to, v_meta);
  if (TG_OP = 'DELETE') then return old; end if;
  return new;
end;
$$;

-- Ledger + obligation transitions under audit. Wallet balance moves are
-- covered via their originating transaction rows.
drop trigger if exists trg_audit_transactions on public.transactions;
create trigger trg_audit_transactions after insert on public.transactions
  for each row execute function public.audit_transition('transaction');
drop trigger if exists trg_audit_debts on public.debts;
create trigger trg_audit_debts after insert or update on public.debts
  for each row execute function public.audit_transition('debt');
drop trigger if exists trg_audit_gexpense on public.group_expenses;
create trigger trg_audit_gexpense after insert on public.group_expenses
  for each row execute function public.audit_transition('group_expense');
drop trigger if exists trg_audit_settlements on public.settlements;
create trigger trg_audit_settlements after insert on public.settlements
  for each row execute function public.audit_transition('settlement');
drop trigger if exists trg_audit_contrib on public.goal_contributions;
create trigger trg_audit_contrib after insert on public.goal_contributions
  for each row execute function public.audit_transition('goal_contribution');
drop trigger if exists trg_audit_payreq on public.payment_requests;
create trigger trg_audit_payreq after insert or update on public.payment_requests
  for each row execute function public.audit_transition('payment_request');

-- ============================================================
-- B. mark_request_paid: recipient confirms settlement of a request.
--
-- The request itself never moves money; the recipient pays through the
-- normal payment pipeline, then marks the request paid. Only the
-- recipient may do so, only from pending, exactly once. The payment
-- reference lives on the settlement/transaction rows (see R5), so this
-- RPC takes no reference parameter.
-- ============================================================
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
  update public.payment_requests
     set status = 'paid', updated_at = now()
   where id = p_request_id returning * into v_req;
  return v_req;
end;
$$;
revoke all on function public.mark_request_paid(uuid) from public;
grant execute on function public.mark_request_paid(uuid) to authenticated;

-- ============================================================
-- C. reconcile_ledger: read-only integrity findings (no repair).
--
-- SECURITY INVOKER + owner-scoped reads: callers see only their own
-- findings. Returns one jsonb per anomaly:
--   {"check": "...", "entity": "...", "entity_id": "...", "detail": "..."}
-- Repair, if ever needed, must be an explicit auditable migration/RPC —
-- never silent, never here.
-- ============================================================
create or replace function public.reconcile_ledger(
  p_since timestamptz default now() - interval '90 days'
) returns setof jsonb
language plpgsql security invoker stable
set search_path = public
as $$
declare
  v_uid uuid;
  v_wallet public.wallets%rowtype;
  v_computed numeric;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;

  -- R1: duplicate idempotency keys (unique index should prevent; report).
  return query
    select jsonb_build_object('check', 'duplicate_idempotency',
      'entity', 'transactions', 'entity_id', idempotency_key,
      'detail', 'key used ' || count(*) || ' times since ' || p_since::text)
    from public.transactions
    where user_id = v_uid and idempotency_key is not null
      and created_at >= p_since
    group by idempotency_key having count(*) > 1;

  -- R2: completed settlements whose debt is not settled.
  return query
    select jsonb_build_object('check', 'settlement_without_settled_debt',
      'entity', 'settlements', 'entity_id', s.id::text,
      'detail', 'settlement completed but debt ' || s.debt_id::text ||
                ' is ' || d.status)
    from public.settlements s
    join public.debts d on d.id = s.debt_id
    where (d.creditor_id = v_uid or d.debtor_id = v_uid)
      and s.status = 'completed' and d.status <> 'settled'
      and s.created_at >= p_since;

  -- R3: settled debts with no settlement row.
  return query
    select jsonb_build_object('check', 'settled_debt_without_settlement',
      'entity', 'debts', 'entity_id', d.id::text,
      'detail', 'debt settled with no settlement row since ' || p_since::text)
    from public.debts d
    where (d.creditor_id = v_uid or d.debtor_id = v_uid)
      and d.status = 'settled' and d.updated_at >= p_since
      and not exists (select 1 from public.settlements s
                      where s.debt_id = d.id);

  -- R4: stored wallet balance vs signed transaction sum.
  select * into v_wallet from public.wallets where user_id = v_uid;
  if found then
    select coalesce(sum(case when direction = 'credit' then amount
                             else -amount end), 0)
      into v_computed
    from public.transactions where user_id = v_uid;
    -- Wallets start at 0 and only RPCs mutate both sides together, so a
    -- persistent drift means a missed or duplicated ledger write.
    if abs(v_wallet.balance - greatest(v_computed, 0)) > 0.01 then
      return query select jsonb_build_object(
        'check', 'wallet_balance_drift', 'entity', 'wallets',
        'entity_id', v_wallet.id::text,
        'detail', 'stored=' || v_wallet.balance::text ||
                  ' computed=' || greatest(v_computed, 0)::text);
    end if;
  end if;

  -- R5: paid requests with no matching settlement or transaction.
  return query
    select jsonb_build_object('check', 'paid_request_without_evidence',
      'entity', 'payment_requests', 'entity_id', r.id::text,
      'detail', 'request paid with no settlement or transaction trace')
    from public.payment_requests r
    where (r.requester_id = v_uid or r.recipient_id = v_uid)
      and r.status = 'paid' and r.updated_at >= p_since
      and not exists (select 1 from public.settlements s
                      where s.created_at >= r.updated_at - interval '1 day'
                        and (s.payer_id = v_uid or s.receiver_id = v_uid)
                        and abs(s.amount - r.amount) < 0.01)
      and not exists (select 1 from public.transactions t
                      where t.user_id = v_uid
                        and t.created_at >= r.updated_at - interval '1 day'
                        and abs(t.amount - r.amount) < 0.01);
  return;
end;
$$;
revoke all on function public.reconcile_ledger(timestamptz) from public;
grant execute on function public.reconcile_ledger(timestamptz) to authenticated;
