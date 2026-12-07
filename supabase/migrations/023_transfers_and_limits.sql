-- 023_transfers_and_limits.sql — Phase 1 wallet-to-wallet transfers,
-- creditor-only debt settlement confirmation, and per-txn/daily debit limits.
--
-- Fixes:
--   H3: transfer_funds(p_recipient_id, p_amount, p_reference, p_note) moves
--       funds atomically between two active wallets (deadlock-safe locking).
--   H4: settle_debt(p_debt_id) requires creditor confirmation (only the
--       creditor can mark an open debt settled without a transfer).
--   M1: check_payment_limits enforces per-transaction (10,000 INR) and daily
--       (25,000 INR) debit caps in create_payment and transfer_funds.

-- ---------- M1: Per-transaction and daily debit limits ----------------------
create or replace function public.check_payment_limits(
  p_user_id uuid,
  p_amount numeric
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_per_txn_limit constant numeric := 10000;
  v_daily_limit constant numeric := 25000;
  v_daily_spent numeric;
begin
  if p_amount > v_per_txn_limit then
    raise exception 'Transaction exceeds per-payment limit'
      using errcode = '22003', hint = 'LIMIT_EXCEEDED';
  end if;

  select coalesce(sum(amount), 0)
    into v_daily_spent
    from public.transactions
   where user_id = p_user_id
     and direction = 'debit'
     and status = 'completed'
     and created_at >= date_trunc('day', now());

  if v_daily_spent + p_amount > v_daily_limit then
    raise exception 'Daily spending limit exceeded'
      using errcode = '22003', hint = 'DAILY_LIMIT_EXCEEDED';
  end if;
end;
$$;
revoke all on function public.check_payment_limits(uuid, numeric) from public;

-- Enforce M1 limits inside create_payment as well.
create or replace function public.create_payment(
  p_merchant text, p_amount numeric, p_reference text,
  p_category text default 'Other'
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
    raise exception 'Wallet not found' using errcode = 'P0002';
  end if;
  if v_wallet.status <> 'active' then
    raise exception 'Wallet is not active' using errcode = '55000';
  end if;

  select * into v_existing from public.transactions
   where user_id = v_uid and reference_id = p_reference;
  if found then return v_existing; end if;

  perform public.check_payment_limits(v_uid, p_amount);

  if v_wallet.balance < p_amount then
    raise exception 'Insufficient balance'
      using errcode = 'P0001', hint = 'INSUFFICIENT_FUNDS';
  end if;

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
       'completed', v_wallet.balance - p_amount)
    returning * into v_txn;
  exception when unique_violation then
    select * into v_existing from public.transactions
     where user_id = v_uid and reference_id = p_reference;
    if found then return v_existing; end if;
    raise;
  end;

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.wallets
     set balance = v_wallet.balance - p_amount,
         updated_at = now()
   where id = v_wallet.id;
  perform set_config('app.bypass_row_guard', 'off', true);

  return v_txn;
end;
$$;
revoke all on function public.create_payment(text, numeric, text, text) from public;
grant execute on function public.create_payment(text, numeric, text, text) to authenticated;

-- ---------- H3: Atomic wallet-to-wallet transfer_funds ---------------------
create or replace function public.transfer_funds(
  p_recipient_id uuid,
  p_amount numeric,
  p_reference text,
  p_note text default null
) returns public.transactions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid;
  v_sender_wallet public.wallets%rowtype;
  v_recipient_wallet public.wallets%rowtype;
  v_existing public.transactions%rowtype;
  v_sender_name text;
  v_recipient_name text;
  v_sender_txn public.transactions%rowtype;
  v_cat_transfer uuid;
  v_cat_receive uuid;
  v_first_uid uuid;
  v_second_uid uuid;
begin
  v_uid := auth.uid();
  if v_uid is null then
    raise exception 'Not authenticated' using errcode = '42501';
  end if;
  if p_recipient_id is null then
    raise exception 'Recipient required' using errcode = '22004';
  end if;
  if p_recipient_id = v_uid then
    raise exception 'Self transfer not allowed' using errcode = '22003';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Invalid amount' using errcode = '22003';
  end if;
  if p_reference is null or length(trim(p_reference)) = 0 then
    raise exception 'Reference required' using errcode = '22004';
  end if;

  -- Lock both wallets in deterministic user_id order to prevent deadlocks.
  if v_uid < p_recipient_id then
    v_first_uid := v_uid;
    v_second_uid := p_recipient_id;
  else
    v_first_uid := p_recipient_id;
    v_second_uid := v_uid;
  end if;

  perform 1 from public.wallets where user_id = v_first_uid for update;
  perform 1 from public.wallets where user_id = v_second_uid for update;

  select * into v_sender_wallet from public.wallets where user_id = v_uid;
  if not found or v_sender_wallet.status <> 'active' then
    raise exception 'Sender wallet is not active' using errcode = '55000';
  end if;

  select * into v_recipient_wallet from public.wallets where user_id = p_recipient_id;
  if not found or v_recipient_wallet.status <> 'active' then
    raise exception 'Recipient wallet unavailable' using errcode = 'P0002';
  end if;

  -- Idempotent replay check after locking.
  select * into v_existing from public.transactions
   where user_id = v_uid and reference_id = p_reference;
  if found then return v_existing; end if;

  perform public.check_payment_limits(v_uid, p_amount);

  if v_sender_wallet.balance < p_amount then
    raise exception 'Insufficient balance'
      using errcode = 'P0001', hint = 'INSUFFICIENT_FUNDS';
  end if;

  select full_name into v_sender_name from public.profiles where user_id = v_uid;
  select full_name into v_recipient_name from public.profiles where user_id = p_recipient_id;
  select id into v_cat_transfer from public.transaction_categories where lower(name) = 'transfer' limit 1;
  select id into v_cat_receive from public.transaction_categories where lower(name) = 'received' limit 1;

  insert into public.transactions
    (wallet_id, user_id, transaction_type, direction, amount, category_id,
     merchant_name, note, payment_method, reference_id, idempotency_key,
     status, balance_after)
  values
    (v_sender_wallet.id, v_uid, 'transfer', 'debit', p_amount, v_cat_transfer,
     coalesce(nullif(trim(v_recipient_name), ''), 'Student'), p_note,
     'student_pay', p_reference, p_reference,
     'completed', v_sender_wallet.balance - p_amount)
  returning * into v_sender_txn;

  insert into public.transactions
    (wallet_id, user_id, transaction_type, direction, amount, category_id,
     merchant_name, note, payment_method, reference_id, idempotency_key,
     status, balance_after)
  values
    (v_recipient_wallet.id, p_recipient_id, 'receive', 'credit', p_amount, v_cat_receive,
     coalesce(nullif(trim(v_sender_name), ''), 'Student'), p_note,
     'student_pay', 'RCV-' || p_reference, 'RCV-' || p_reference,
     'completed', v_recipient_wallet.balance + p_amount);

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.wallets
     set balance = v_sender_wallet.balance - p_amount,
         updated_at = now()
   where id = v_sender_wallet.id;
  update public.wallets
     set balance = v_recipient_wallet.balance + p_amount,
         updated_at = now()
   where id = v_recipient_wallet.id;
  perform set_config('app.bypass_row_guard', 'off', true);

  return v_sender_txn;
end;
$$;
revoke all on function public.transfer_funds(uuid, numeric, text, text) from public;
grant execute on function public.transfer_funds(uuid, numeric, text, text) to authenticated;

-- ---------- H4: Creditor-only confirmation on settle_debt -------------------
create or replace function public.settle_debt(p_debt_id uuid)
returns public.settlements
language plpgsql
security definer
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
  -- Only the creditor may confirm an external settlement without a transfer.
  if v_uid <> v_debt.creditor_id then
    raise exception 'Only the creditor can confirm settlement'
      using errcode = '42501';
  end if;

  v_ref := 'STL-' || replace(p_debt_id::text, '-', '');
  if v_debt.status = 'settled' then
    select * into v_settle from public.settlements
     where debt_id = p_debt_id order by created_at desc limit 1;
    if found then return v_settle; end if;
    raise exception 'Debt is not open' using errcode = '22000';
  end if;
  if v_debt.status <> 'open' then
    raise exception 'Debt is not open' using errcode = '22000';
  end if;

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.debts set status = 'settled', updated_at = now()
   where id = p_debt_id;
  perform set_config('app.bypass_row_guard', 'off', true);

  insert into public.settlements
    (debt_id, payer_id, receiver_id, amount, status, reference_id)
  values (p_debt_id, v_debt.debtor_id, v_debt.creditor_id, v_debt.amount,
    'completed', v_ref)
  returning * into v_settle;

  return v_settle;
end;
$$;
revoke all on function public.settle_debt(uuid) from public;
grant execute on function public.settle_debt(uuid) to authenticated;
