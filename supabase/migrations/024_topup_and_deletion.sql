-- 024_topup_and_deletion.sql — Phase 2 top-up intent ledger bridge &
-- GDPR/store-compliant account anonymization/closure.
--
-- Fixes:
--   H1: topup_intents table + service_role-only credit_topup(provider_ref)
--       + simulation guard & 5,000 INR cap on add_funds.
--   H6: delete_my_account() anonymizes PII in profiles/financial_profiles
--       and closes the wallet while keeping immutable ledger rows intact.

-- ---------- H1: topup_intents + credit_topup + add_funds guard --------------
create table if not exists public.topup_intents (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  amount numeric(12,2) not null check (amount > 0),
  currency text not null default 'INR',
  provider text not null,
  provider_reference text not null unique,
  status text not null default 'created'
    check (status in ('created', 'pending', 'succeeded', 'failed', 'cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.topup_intents enable row level security;
drop policy if exists p_topup_intents_select on public.topup_intents;
create policy p_topup_intents_select on public.topup_intents
  for select using (auth.uid() = user_id);
revoke insert, update, delete on public.topup_intents from authenticated, anon;

create or replace function public.credit_topup(p_provider_reference text)
returns public.transactions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_intent public.topup_intents%rowtype;
  v_event public.provider_events%rowtype;
  v_wallet public.wallets%rowtype;
  v_existing public.transactions%rowtype;
  v_cat uuid;
  v_txn public.transactions%rowtype;
  v_key text;
begin
  if p_provider_reference is null or length(trim(p_provider_reference)) = 0 then
    raise exception 'Provider reference required' using errcode = '22004';
  end if;

  select * into v_intent
    from public.topup_intents
   where provider_reference = p_provider_reference
   for update;
  if not found then
    raise exception 'Top-up intent not found' using errcode = 'P0002';
  end if;

  v_key := 'topup:' || p_provider_reference;
  select * into v_existing
    from public.transactions
   where user_id = v_intent.user_id and reference_id = v_key;
  if found then
    return v_existing;
  end if;

  select * into v_event
    from public.provider_events
   where provider = v_intent.provider
     and provider_reference = p_provider_reference
     and status = 'succeeded'
   order by created_at desc
   limit 1
   for update;
  if not found then
    raise exception 'No succeeded provider event' using errcode = '22000';
  end if;

  if v_event.amount is distinct from v_intent.amount
     or upper(coalesce(v_event.currency, 'INR')) <> upper(v_intent.currency) then
    raise exception 'Provider amount/currency mismatch' using errcode = '22003';
  end if;

  select * into v_wallet
    from public.wallets
   where user_id = v_intent.user_id
   for update;
  if not found or v_wallet.status <> 'active' then
    raise exception 'Wallet is not active' using errcode = '55000';
  end if;

  select id into v_cat
    from public.transaction_categories
   where lower(name) = 'topup' limit 1;

  insert into public.transactions
    (wallet_id, user_id, transaction_type, direction, amount, category_id,
     merchant_name, payment_method, reference_id, idempotency_key,
     status, balance_after)
  values
    (v_wallet.id, v_intent.user_id, 'top_up', 'credit', v_intent.amount, v_cat,
     'Wallet Top-up', 'upi', v_key, v_key,
     'completed', v_wallet.balance + v_intent.amount)
  returning * into v_txn;

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.wallets
     set balance = v_wallet.balance + v_intent.amount,
         updated_at = now()
   where id = v_wallet.id;
  perform set_config('app.bypass_row_guard', 'off', true);

  update public.topup_intents
     set status = 'succeeded', updated_at = now()
   where id = v_intent.id;
  update public.provider_events
     set applied = true
   where id = v_event.id;

  return v_txn;
end;
$$;
revoke all on function public.credit_topup(text) from public, authenticated, anon;
grant execute on function public.credit_topup(text) to service_role;

-- Guard add_funds behind explicit app.simulation = 'on' and cap at 5,000 INR.
create or replace function public.add_funds(
  p_amount numeric, p_reference text
) returns public.transactions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid;
  v_wallet public.wallets%rowtype;
  v_existing public.transactions%rowtype;
  v_cat uuid;
  v_txn public.transactions%rowtype;
begin
  if coalesce(current_setting('app.simulation', true), 'off') <> 'on' then
    raise exception 'Simulated top-up is disabled' using errcode = '42501';
  end if;

  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  if p_amount is null or p_amount <= 0 or p_amount > 5000 then
    raise exception 'Invalid amount' using errcode = '22003';
  end if;
  if p_reference is null or length(trim(p_reference)) = 0 then
    raise exception 'Reference required' using errcode = '22004';
  end if;

  select * into v_wallet from public.wallets
   where user_id = v_uid for update;
  if not found or v_wallet.status <> 'active' then
    raise exception 'Wallet is not active' using errcode = '55000';
  end if;

  select * into v_existing from public.transactions
   where user_id = v_uid and reference_id = p_reference;
  if found then return v_existing; end if;

  select id into v_cat from public.transaction_categories
   where lower(name) = 'topup' limit 1;

  insert into public.transactions
    (wallet_id, user_id, transaction_type, direction, amount, category_id,
     merchant_name, payment_method, reference_id, idempotency_key,
     status, balance_after)
  values
    (v_wallet.id, v_uid, 'top_up', 'credit', p_amount, v_cat,
     'Wallet Top-up', 'student_pay', p_reference, p_reference,
     'completed', v_wallet.balance + p_amount)
  returning * into v_txn;

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.wallets
     set balance = v_wallet.balance + p_amount,
         updated_at = now()
   where id = v_wallet.id;
  perform set_config('app.bypass_row_guard', 'off', true);

  return v_txn;
end;
$$;
revoke all on function public.add_funds(numeric, text) from public;
grant execute on function public.add_funds(numeric, text) to authenticated;

-- ---------- H6: Server-side account anonymization & wallet closure ----------
create or replace function public.delete_my_account()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;

  update public.profiles
     set full_name = 'Deleted User',
         college_name = null,
         course = null,
         academic_year = null,
         living_situation = null,
         avatar_url = null,
         student_id = null,
         updated_at = now()
   where user_id = v_uid;

  update public.financial_profiles
     set monthly_income = 0,
         fixed_commitments = 0,
         savings_target = 0,
         current_balance = 0,
         updated_at = now()
   where user_id = v_uid;

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.wallets
     set status = 'closed',
         updated_at = now()
   where user_id = v_uid;
  perform set_config('app.bypass_row_guard', 'off', true);
end;
$$;
revoke all on function public.delete_my_account() from public;
grant execute on function public.delete_my_account() to authenticated;
