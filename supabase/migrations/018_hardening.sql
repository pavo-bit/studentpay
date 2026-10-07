-- 018_hardening.sql — backend-authoritative hardening.
--
-- Goals:
--  1. Financial writes go through SECURITY DEFINER RPCs that validate
--     auth.uid() ownership/membership inside a single DB transaction.
--     Direct client writes to ledger tables are denied or guard-railed.
--  2. Idempotency enforced at the DB layer (unique constraints + replay).
--  3. Atomic multi-row payment operations (row locks, single txn).
--  4. Group reads include the owner; membership changes are owner/admin-only.
--  5. Payment requests persist separately from completed ledger transactions.
--
-- This migration is additive and re-runnable (IF NOT EXISTS / DROP IF EXISTS
-- / CREATE OR REPLACE throughout). It does not rewrite history.

-- ============================================================
-- A. payment_requests table (request ≠ completed transaction)
-- A request never touches balances; only settlement does.
-- ============================================================
create table if not exists public.payment_requests (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null references auth.users(id) on delete cascade,
  recipient_id uuid references auth.users(id) on delete set null,
  recipient_label text,
  amount numeric(12,2) not null check (amount > 0),
  note text,
  status text not null default 'pending'
    check (status in ('pending', 'paid', 'cancelled', 'expired')),
  idempotency_key text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (recipient_id is not null or recipient_label is not null),
  check (recipient_id is null or requester_id <> recipient_id)
);

create unique index if not exists uq_payreq_requester_key
  on public.payment_requests (requester_id, idempotency_key)
  where idempotency_key is not null;

drop trigger if exists trg_payreq_updated on public.payment_requests;
create trigger trg_payreq_updated before update on public.payment_requests
  for each row execute function public.handle_updated_at();

alter table public.payment_requests enable row level security;

-- ============================================================
-- B. Idempotency columns + constraints
-- ============================================================
alter table public.goal_contributions
  add column if not exists idempotency_key text;
create unique index if not exists uq_contrib_goal_key
  on public.goal_contributions (goal_id, idempotency_key)
  where idempotency_key is not null;

alter table public.group_expenses
  add column if not exists idempotency_key text;
create unique index if not exists uq_gexpense_group_key
  on public.group_expenses (group_id, idempotency_key)
  where idempotency_key is not null;

-- Idempotent replay for transactions even when reference differs:
-- idempotency_key gets its own partial unique index.
create unique index if not exists uq_txn_user_idem
  on public.transactions (user_id, idempotency_key)
  where idempotency_key is not null;

-- Defensive balance guards (spend-tracking wallet clamps at zero in RPCs,
-- so stored balances must never go negative).
do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'chk_wallet_balance_nonneg'
  ) then
    alter table public.wallets
      add constraint chk_wallet_balance_nonneg check (balance >= 0);
  end if;
  if not exists (
    select 1 from pg_constraint where conname = 'chk_fin_balance_nonneg'
  ) then
    alter table public.financial_profiles
      add constraint chk_fin_balance_nonneg check (current_available_balance >= 0);
  end if;
end
$$;

-- ============================================================
-- C. Guard helpers + triggers (defense in depth behind RLS)
--
-- RPCs below run as SECURITY DEFINER and set
--   app.bypass_row_guard = 'on'
-- for their own writes. Direct client writes run with the flag off,
-- so the guards reject forged ledger mutations while RPCs pass.
-- ============================================================
create or replace function public._guard_bypass_on()
returns boolean
language sql stable
set search_path = public
as $$
  select coalesce(current_setting('app.bypass_row_guard', true), 'off') = 'on';
$$;

-- Wallets: clients may update status only; balance/currency/user linkage
-- change exclusively through RPCs.
create or replace function public.guard_wallet_row()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if public._guard_bypass_on() then return new; end if;
  if new.balance is distinct from old.balance then
    raise exception 'Wallet balance is RPC-managed.' using errcode = '42501';
  end if;
  if new.currency is distinct from old.currency then
    raise exception 'Wallet currency is immutable.' using errcode = '42501';
  end if;
  if new.user_id is distinct from old.user_id then
    raise exception 'Wallet ownership is immutable.' using errcode = '42501';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_wallet on public.wallets;
create trigger trg_guard_wallet before update on public.wallets
  for each row execute function public.guard_wallet_row();

-- Goals: current_amount / status advance only via add_goal_contribution.
-- Name, target, dates, category, icon stay client-editable.
create or replace function public.guard_goal_row()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if public._guard_bypass_on() then return new; end if;
  if new.current_amount is distinct from old.current_amount then
    raise exception 'Goal progress is RPC-managed.' using errcode = '42501';
  end if;
  if new.status is distinct from old.status then
    raise exception 'Goal status is RPC-managed.' using errcode = '42501';
  end if;
  if new.user_id is distinct from old.user_id then
    raise exception 'Goal ownership is immutable.' using errcode = '42501';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_goal on public.savings_goals;
create trigger trg_guard_goal before update on public.savings_goals
  for each row execute function public.guard_goal_row();

-- Transactions: wallet must belong to the author; author must be caller.
-- Applies to direct inserts AND RPC inserts (RPC sets bypass only for the
-- wallet-balance update, not for the ledger insert — see RPC bodies).
create or replace function public.guard_transaction_row()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_owner uuid;
begin
  if new.user_id is distinct from auth.uid() then
    raise exception 'Transaction author must be the caller.' using errcode = '42501';
  end if;
  select w.user_id into v_owner from public.wallets w where w.id = new.wallet_id;
  if not found or v_owner is distinct from new.user_id then
    raise exception 'Wallet does not belong to the caller.' using errcode = '42501';
  end if;
  if new.amount is null or new.amount <= 0 then
    raise exception 'Invalid amount' using errcode = '22003';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_transaction on public.transactions;
create trigger trg_guard_transaction before insert on public.transactions
  for each row execute function public.guard_transaction_row();

-- Insights / notifications: clients may flip is_read only.
create or replace function public.guard_read_flag_only()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if public._guard_bypass_on() then return new; end if;
  if new.user_id is distinct from old.user_id then
    raise exception 'Ownership is immutable.' using errcode = '42501';
  end if;
  if new.title is distinct from old.title
     or new.message is distinct from old.message
     or new.severity is distinct from old.severity
     or new.type is distinct from old.type
     or (new.metadata is distinct from old.metadata) then
    raise exception 'Only read state may be changed.' using errcode = '42501';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_insight on public.financial_insights;
create trigger trg_guard_insight before update on public.financial_insights
  for each row execute function public.guard_read_flag_only();
drop trigger if exists trg_guard_notif on public.notifications;
create trigger trg_guard_notif before update on public.notifications
  for each row execute function public.guard_read_flag_only();

-- Payment requests: only the settle RPC may mark a request paid.
create or replace function public.guard_payment_request_row()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if public._guard_bypass_on() then return new; end if;
  if old.status <> 'pending' then
    raise exception 'Request is no longer pending.' using errcode = '22000';
  end if;
  if new.status = 'paid' then
    raise exception 'Requests are settled via payment only.' using errcode = '42501';
  end if;
  if new.status not in ('pending', 'cancelled', 'expired') then
    raise exception 'Invalid request status.' using errcode = '22003';
  end if;
  if new.requester_id is distinct from old.requester_id
     or new.amount is distinct from old.amount then
    raise exception 'Request terms are immutable.' using errcode = '42501';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_guard_payreq on public.payment_requests;
create trigger trg_guard_payreq before update on public.payment_requests
  for each row execute function public.guard_payment_request_row();

-- Auto-membership: the group owner is always a member, so owner reads
-- (which are membership-gated) keep working.
create or replace function public.add_owner_membership()
returns trigger
language plpgsql security definer
set search_path = public
as $$
begin
  insert into public.group_members (group_id, user_id, role)
  values (new.id, new.owner_id, 'owner')
  on conflict (group_id, user_id) do nothing;
  return new;
end;
$$;
drop trigger if exists trg_group_owner_member on public.expense_groups;
create trigger trg_group_owner_member after insert on public.expense_groups
  for each row execute function public.add_owner_membership();

-- ============================================================
-- D. RLS tightening
-- ============================================================

-- Transactions become RPC-only for writes: drop the direct-insert policy.
-- Reads stay owner-scoped. (No UPDATE/DELETE policies: immutable ledger +
-- forbid_completed_txn_mutation trigger.)
drop policy if exists p_txn_insert on public.transactions;

-- Group reads: owner sees their groups even before the membership row lands.
drop policy if exists p_members_read on public.group_members;
create policy p_members_read on public.group_members
  for select using (
    public.is_group_member(group_id)
    or exists (select 1 from public.expense_groups g
               where g.id = group_members.group_id and g.owner_id = auth.uid())
  );
drop policy if exists p_gexpense_member_read on public.group_expenses;
create policy p_gexpense_member_read on public.group_expenses
  for select using (
    public.is_group_member(group_id)
    or exists (select 1 from public.expense_groups g
               where g.id = group_expenses.group_id and g.owner_id = auth.uid())
  );
drop policy if exists p_splits_member_read on public.expense_splits;
create policy p_splits_member_read on public.expense_splits
  for select using (
    public.is_group_member(public.group_of_expense(expense_id))
    or exists (select 1 from public.group_expenses e
               join public.expense_groups g on g.id = e.group_id
               where e.id = expense_splits.expense_id and g.owner_id = auth.uid())
  );

-- Group membership writes: owner or admin only (joins/leaves via RPC too).
drop policy if exists p_members_owner_insert on public.group_members;
create policy p_members_owner_insert on public.group_members
  for insert with check (
    exists (select 1 from public.expense_groups g
            where g.id = group_members.group_id and g.owner_id = auth.uid())
    or exists (select 1 from public.group_members m
               where m.group_id = group_members.group_id
                 and m.user_id = auth.uid()
                 and m.role in ('owner', 'admin'))
  );
drop policy if exists p_members_self_leave on public.group_members;
create policy p_members_self_leave on public.group_members
  for delete using (
    auth.uid() = user_id
    or exists (select 1 from public.expense_groups g
               where g.id = group_id and g.owner_id = auth.uid())
  );

-- Group expense / split / debt / settlement writes stay RPC-only:
-- no direct INSERT/UPDATE/DELETE policies (deny by default, DEFINER RPCs
-- bypass RLS). Nothing to drop — assert the absence defensively by
-- removing any accidentally-added permissive policies from earlier work.
drop policy if exists p_gexpense_insert on public.group_expenses;
drop policy if exists p_gexpense_update on public.group_expenses;
drop policy if exists p_splits_insert on public.expense_splits;
drop policy if exists p_splits_update on public.expense_splits;
drop policy if exists p_debts_insert on public.debts;
drop policy if exists p_debts_update on public.debts;
drop policy if exists p_settle_insert on public.settlements;
drop policy if exists p_contrib_insert on public.goal_contributions;

-- Payment requests: parties read; requester creates; updates guard-railed.
drop policy if exists p_payreq_select on public.payment_requests;
create policy p_payreq_select on public.payment_requests
  for select using (
    auth.uid() = requester_id
    or (recipient_id is not null and auth.uid() = recipient_id)
  );
drop policy if exists p_payreq_insert on public.payment_requests;
create policy p_payreq_insert on public.payment_requests
  for insert with check (auth.uid() = requester_id);
drop policy if exists p_payreq_update on public.payment_requests;
create policy p_payreq_update on public.payment_requests
  for update using (
    auth.uid() = requester_id
    or (recipient_id is not null and auth.uid() = recipient_id)
  ) with check (
    auth.uid() = requester_id
    or (recipient_id is not null and auth.uid() = recipient_id)
  );

-- ============================================================
-- E. Hardened RPCs (SECURITY DEFINER, auth.uid()-authoritative)
--
-- DEFINER is required: ledger writes have NO direct RLS policies, so only
-- these functions (which re-validate caller, ownership, membership,
-- amounts, and idempotency) can mutate financial state.
-- ============================================================

-- E1. create_payment (rewrite): atomic, locked, idempotent.
-- Drops the pre-hardening SECURITY INVOKER variants whose signatures differ
-- so no insecure overload survives beside the hardened one.
drop function if exists public.add_goal_contribution(uuid, numeric, text);
drop function if exists public.create_group_expense(uuid, numeric, text, jsonb);
create or replace function public.create_payment(
  p_merchant text, p_amount numeric, p_reference text,
  p_category text default 'Other'
) returns public.transactions
language plpgsql security definer
set search_path = public
as $$
declare
  v_uid uuid;
  v_wallet public.wallets%rowtype;
  v_existing public.transactions%rowtype;
  v_cat uuid;
  v_txn public.transactions%rowtype;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Invalid amount' using errcode = '22003';
  end if;
  if p_reference is null or length(trim(p_reference)) = 0 then
    raise exception 'Reference required' using errcode = '22004';
  end if;

  -- Lock (or race-safely create) the caller's wallet.
  select * into v_wallet from public.wallets
   where user_id = v_uid for update;
  if not found then
    begin
      insert into public.wallets (user_id, currency, balance, status)
      values (v_uid, 'INR', 0, 'active') returning * into v_wallet;
    exception when unique_violation then
      select * into v_wallet from public.wallets
       where user_id = v_uid for update;
    end;
  end if;
  if v_wallet.status <> 'active' then
    raise exception 'Wallet is not active' using errcode = '55000';
  end if;

  -- Idempotent replay first (safe retry returns the original row).
  select * into v_existing from public.transactions
   where user_id = v_uid and reference_id = p_reference;
  if found then return v_existing; end if;

  select id into v_cat from public.transaction_categories
   where lower(name) = lower(coalesce(p_category, 'Other')) limit 1;

  begin
    insert into public.transactions
      (wallet_id, user_id, transaction_type, direction, amount, category_id,
       merchant_name, payment_method, reference_id, idempotency_key,
       status, balance_after)
    values
      (v_wallet.id, v_uid, 'payment', 'debit', p_amount, v_cat,
       p_merchant, 'student_pay', p_reference, p_reference,
       'completed', greatest(v_wallet.balance - p_amount, 0))
    returning * into v_txn;
  exception when unique_violation then
    -- Concurrent duplicate: return the winner instead of double-spending.
    select * into v_existing from public.transactions
     where user_id = v_uid and reference_id = p_reference;
    if found then return v_existing; end if;
    raise;
  end;

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.wallets set balance = greatest(balance - p_amount, 0),
    updated_at = now() where id = v_wallet.id;
  perform set_config('app.bypass_row_guard', 'off', true);

  return v_txn;
end;
$$;
revoke all on function public.create_payment(text, numeric, text, text) from public;
grant execute on function public.create_payment(text, numeric, text, text) to authenticated;

-- E2. add_funds (new): top-up credit, idempotent, atomic.
create or replace function public.add_funds(
  p_amount numeric, p_reference text
) returns public.transactions
language plpgsql security definer
set search_path = public
as $$
declare
  v_uid uuid;
  v_wallet public.wallets%rowtype;
  v_existing public.transactions%rowtype;
  v_txn public.transactions%rowtype;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Invalid amount' using errcode = '22003';
  end if;
  if p_reference is null or length(trim(p_reference)) = 0 then
    raise exception 'Reference required' using errcode = '22004';
  end if;

  select * into v_wallet from public.wallets
   where user_id = v_uid for update;
  if not found then
    begin
      insert into public.wallets (user_id, currency, balance, status)
      values (v_uid, 'INR', 0, 'active') returning * into v_wallet;
    exception when unique_violation then
      select * into v_wallet from public.wallets
       where user_id = v_uid for update;
    end;
  end if;
  if v_wallet.status <> 'active' then
    raise exception 'Wallet is not active' using errcode = '55000';
  end if;

  select * into v_existing from public.transactions
   where user_id = v_uid and reference_id = p_reference;
  if found then return v_existing; end if;

  begin
    insert into public.transactions
      (wallet_id, user_id, transaction_type, direction, amount,
       merchant_name, payment_method, reference_id, idempotency_key,
       status, balance_after)
    values
      (v_wallet.id, v_uid, 'top_up', 'credit', p_amount,
       'Wallet top-up', 'student_pay', p_reference, p_reference,
       'completed', v_wallet.balance + p_amount)
    returning * into v_txn;
  exception when unique_violation then
    select * into v_existing from public.transactions
     where user_id = v_uid and reference_id = p_reference;
    if found then return v_existing; end if;
    raise;
  end;

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.wallets set balance = balance + p_amount,
    updated_at = now() where id = v_wallet.id;
  perform set_config('app.bypass_row_guard', 'off', true);

  return v_txn;
end;
$$;
revoke all on function public.add_funds(numeric, text) from public;
grant execute on function public.add_funds(numeric, text) to authenticated;

-- E3. add_goal_contribution (rewrite): locked, idempotent, auto-completes.
create or replace function public.add_goal_contribution(
  p_goal_id uuid, p_amount numeric, p_note text default null,
  p_idempotency_key text default null
) returns public.savings_goals
language plpgsql security definer
set search_path = public
as $$
declare
  v_uid uuid;
  v_goal public.savings_goals%rowtype;
  v_dup uuid;
  v_new_total numeric;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Invalid amount' using errcode = '22003';
  end if;

  select * into v_goal from public.savings_goals
   where id = p_goal_id for update;
  if not found or v_goal.user_id is distinct from v_uid then
    raise exception 'Goal not found or access denied' using errcode = '42501';
  end if;
  if v_goal.status in ('completed', 'cancelled') then
    raise exception 'Goal is closed' using errcode = '22000';
  end if;

  -- Idempotent replay: same key returns the goal without double-counting.
  if p_idempotency_key is not null and length(trim(p_idempotency_key)) > 0 then
    select id into v_dup from public.goal_contributions
     where goal_id = p_goal_id and idempotency_key = p_idempotency_key limit 1;
    if found then
      select * into v_goal from public.savings_goals where id = p_goal_id;
      return v_goal;
    end if;
  end if;

  begin
    insert into public.goal_contributions (goal_id, user_id, amount, note, idempotency_key)
    values (p_goal_id, v_uid, p_amount, p_note,
      nullif(trim(coalesce(p_idempotency_key, '')), ''));
  exception when unique_violation then
    select * into v_goal from public.savings_goals where id = p_goal_id;
    return v_goal;
  end;

  v_new_total := least(v_goal.current_amount + p_amount, v_goal.target_amount);

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.savings_goals
     set current_amount = v_new_total,
         status = case when v_new_total >= target_amount then 'completed'::goal_status
                       else status end,
         updated_at = now()
   where id = p_goal_id returning * into v_goal;
  perform set_config('app.bypass_row_guard', 'off', true);
  return v_goal;
end;
$$;
revoke all on function public.add_goal_contribution(uuid, numeric, text, text) from public;
grant execute on function public.add_goal_contribution(uuid, numeric, text, text) to authenticated;

-- E4. create_group_expense (rewrite): membership-validated, atomic, idempotent.
create or replace function public.create_group_expense(
  p_group_id uuid, p_total numeric, p_description text, p_splits jsonb,
  p_idempotency_key text default null
) returns public.group_expenses
language plpgsql security definer
set search_path = public
as $$
declare
  v_uid uuid;
  v_sum numeric := 0;
  v_item jsonb;
  v_expense public.group_expenses%rowtype;
  v_split_uid uuid;
  v_share numeric;
  v_seen uuid[] := '{}';
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  if not public.is_group_member(p_group_id) then
    raise exception 'Not a group member' using errcode = '42501';
  end if;
  if p_total is null or p_total <= 0 then
    raise exception 'Invalid total' using errcode = '22003';
  end if;
  if p_splits is null or jsonb_typeof(p_splits) <> 'array'
     or jsonb_array_length(p_splits) = 0 then
    raise exception 'Splits required' using errcode = '22003';
  end if;

  -- Idempotent replay.
  if p_idempotency_key is not null and length(trim(p_idempotency_key)) > 0 then
    select * into v_expense from public.group_expenses
     where group_id = p_group_id and idempotency_key = p_idempotency_key limit 1;
    if found then return v_expense; end if;
  end if;

  -- Validate every split BEFORE writing anything (atomicity).
  for v_item in select * from jsonb_array_elements(p_splits) loop
    begin
      v_split_uid := (v_item->>'user_id')::uuid;
    exception when others then
      raise exception 'Invalid split user' using errcode = '22003';
    end;
    v_share := coalesce((v_item->>'share')::numeric, 0);
    if v_share is null or v_share <= 0 then
      raise exception 'Each share must be positive' using errcode = '22003';
    end if;
    if v_split_uid = any (v_seen) then
      raise exception 'Duplicate split user' using errcode = '22003';
    end if;
    v_seen := v_seen || v_split_uid;
    if not exists (select 1 from public.group_members m
                   where m.group_id = p_group_id and m.user_id = v_split_uid) then
      raise exception 'Split user is not a group member' using errcode = '42501';
    end if;
    v_sum := v_sum + v_share;
  end loop;
  if abs(v_sum - p_total) > 0.01 then
    raise exception 'Split shares must sum to total' using errcode = '22003';
  end if;

  begin
    insert into public.group_expenses (group_id, paid_by, total_amount, description, idempotency_key)
    values (p_group_id, v_uid, p_total, p_description,
      nullif(trim(coalesce(p_idempotency_key, '')), ''))
    returning * into v_expense;
  exception when unique_violation then
    select * into v_expense from public.group_expenses
     where group_id = p_group_id and idempotency_key = p_idempotency_key limit 1;
    if found then return v_expense; end if;
    raise;
  end;

  for v_item in select * from jsonb_array_elements(p_splits) loop
    v_split_uid := (v_item->>'user_id')::uuid;
    v_share := (v_item->>'share')::numeric;
    insert into public.expense_splits (expense_id, user_id, share_amount)
    values (v_expense.id, v_split_uid, v_share);
    if v_split_uid <> v_uid then
      insert into public.debts (creditor_id, debtor_id, amount,
        source_type, source_id, status)
      values (v_uid, v_split_uid, v_share, 'group_expense', v_expense.id, 'open');
    end if;
  end loop;
  return v_expense;
end;
$$;
revoke all on function public.create_group_expense(uuid, numeric, text, jsonb, text) from public;
grant execute on function public.create_group_expense(uuid, numeric, text, jsonb, text) to authenticated;

-- E5. settle_debt (rewrite): locked, authorized, idempotent replay.
create or replace function public.settle_debt(p_debt_id uuid)
returns public.settlements
language plpgsql security definer
set search_path = public
as $$
declare
  v_uid uuid;
  v_debt public.debts%rowtype;
  v_settle public.settlements%rowtype;
  v_ref text;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  select * into v_debt from public.debts where id = p_debt_id for update;
  if not found then
    raise exception 'Debt not found' using errcode = 'P0002';
  end if;
  if v_uid <> v_debt.creditor_id and v_uid <> v_debt.debtor_id then
    raise exception 'Access denied' using errcode = '42501';
  end if;
  v_ref := 'STL-' || replace(p_debt_id::text, '-', '');
  if v_debt.status = 'settled' then
    -- Idempotent replay: settling twice returns the original settlement.
    select * into v_settle from public.settlements
     where debt_id = p_debt_id order by created_at desc limit 1;
    if found then return v_settle; end if;
    raise exception 'Debt is not open' using errcode = '22000';
  end if;
  if v_debt.status <> 'open' then
    raise exception 'Debt is not open' using errcode = '22000';
  end if;

  update public.debts set status = 'settled', updated_at = now()
   where id = p_debt_id;

  begin
    insert into public.settlements
      (debt_id, payer_id, receiver_id, amount, status, reference_id)
    values (p_debt_id, v_debt.debtor_id, v_debt.creditor_id, v_debt.amount,
      'completed', v_ref)
    returning * into v_settle;
  exception when unique_violation then
    select * into v_settle from public.settlements
     where reference_id = v_ref limit 1;
    if found then return v_settle; end if;
    raise;
  end;
  return v_settle;
end;
$$;
revoke all on function public.settle_debt(uuid) from public;
grant execute on function public.settle_debt(uuid) to authenticated;

-- E6. request_money (new): obligation record only — never moves balances.
create or replace function public.request_money(
  p_recipient_id uuid, p_amount numeric,
  p_note text default null, p_idempotency_key text default null
) returns public.payment_requests
language plpgsql security definer
set search_path = public
as $$
declare
  v_uid uuid;
  v_existing public.payment_requests%rowtype;
  v_req public.payment_requests%rowtype;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  if p_recipient_id is null or p_recipient_id = v_uid then
    raise exception 'Invalid recipient' using errcode = '22003';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Invalid amount' using errcode = '22003';
  end if;
  if p_idempotency_key is not null and length(trim(p_idempotency_key)) > 0 then
    select * into v_existing from public.payment_requests
     where requester_id = v_uid and idempotency_key = p_idempotency_key limit 1;
    if found then return v_existing; end if;
  end if;
  begin
    insert into public.payment_requests
      (requester_id, recipient_id, amount, note, status, idempotency_key)
    values (v_uid, p_recipient_id, p_amount, p_note, 'pending',
      nullif(trim(coalesce(p_idempotency_key, '')), ''))
    returning * into v_req;
  exception when unique_violation then
    select * into v_existing from public.payment_requests
     where requester_id = v_uid and idempotency_key = p_idempotency_key limit 1;
    if found then return v_existing; end if;
    raise;
  end;
  return v_req;
end;
$$;
revoke all on function public.request_money(uuid, numeric, text, text) from public;
grant execute on function public.request_money(uuid, numeric, text, text) to authenticated;

-- E7. add_group_member (new): owner/admin-gated membership changes.
create or replace function public.add_group_member(
  p_group_id uuid, p_user_id uuid
) returns public.group_members
language plpgsql security definer
set search_path = public
as $$
declare
  v_uid uuid;
  v_row public.group_members%rowtype;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  if p_user_id is null then
    raise exception 'Invalid user' using errcode = '22003';
  end if;
  if not exists (
    select 1 from public.expense_groups g
     where g.id = p_group_id and g.owner_id = v_uid
  ) and not exists (
    select 1 from public.group_members m
     where m.group_id = p_group_id and m.user_id = v_uid
       and m.role in ('owner', 'admin')
  ) then
    raise exception 'Only owners or admins may add members' using errcode = '42501';
  end if;
  begin
    insert into public.group_members (group_id, user_id, role)
    values (p_group_id, p_user_id, 'member')
    returning * into v_row;
  exception when unique_violation then
    raise exception 'Already a member' using errcode = '23505';
  end;
  return v_row;
end;
$$;
revoke all on function public.add_group_member(uuid, uuid) from public;
grant execute on function public.add_group_member(uuid, uuid) to authenticated;

-- ============================================================
-- F. Indexes for hardened query paths
-- ============================================================
create index if not exists idx_gexpenses_group
  on public.group_expenses (group_id);
create index if not exists idx_splits_expense
  on public.expense_splits (expense_id);
create index if not exists idx_splits_user
  on public.expense_splits (user_id);
create index if not exists idx_settlements_debt
  on public.settlements (debt_id);
create index if not exists idx_txn_idem_key
  on public.transactions (idempotency_key)
  where idempotency_key is not null;
create index if not exists idx_contrib_user
  on public.goal_contributions (user_id);
create index if not exists idx_payreq_requester
  on public.payment_requests (requester_id);
create index if not exists idx_payreq_recipient
  on public.payment_requests (recipient_id);
create index if not exists idx_payreq_status
  on public.payment_requests (status);
