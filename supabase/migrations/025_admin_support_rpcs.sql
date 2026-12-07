-- 025_admin_support_rpcs.sql — Service-role-only admin & support operations.
--
-- Fixes L11:
--   - freeze_wallet(p_user_id, p_reason)
--   - refund_transaction(p_txn_id, p_reason)
--   - adjust_wallet(p_user_id, p_amount, p_reason, p_reference)

create or replace function public.freeze_wallet(
  p_user_id uuid,
  p_reason text
) returns public.wallets
language plpgsql
security definer
set search_path = public
as $$
declare
  v_wallet public.wallets%rowtype;
begin
  if p_user_id is null then
    raise exception 'User required' using errcode = '22004';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'Reason required' using errcode = '22004';
  end if;

  select * into v_wallet from public.wallets
   where user_id = p_user_id for update;
  if not found then
    raise exception 'Wallet not found' using errcode = 'P0002';
  end if;

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.wallets
     set status = 'frozen',
         updated_at = now()
   where id = v_wallet.id
   returning * into v_wallet;
  perform set_config('app.bypass_row_guard', 'off', true);

  return v_wallet;
end;
$$;
revoke all on function public.freeze_wallet(uuid, text) from public, authenticated, anon;
grant execute on function public.freeze_wallet(uuid, text) to service_role;

create or replace function public.refund_transaction(
  p_txn_id uuid,
  p_reason text
) returns public.transactions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_orig public.transactions%rowtype;
  v_wallet public.wallets%rowtype;
  v_existing public.transactions%rowtype;
  v_refund public.transactions%rowtype;
  v_ref text;
begin
  if p_txn_id is null then
    raise exception 'Transaction required' using errcode = '22004';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'Reason required' using errcode = '22004';
  end if;

  select * into v_orig from public.transactions where id = p_txn_id;
  if not found then
    raise exception 'Transaction not found' using errcode = 'P0002';
  end if;
  if v_orig.status <> 'completed' or v_orig.direction <> 'debit' then
    raise exception 'Only completed debit transactions can be refunded'
      using errcode = '22000';
  end if;

  v_ref := 'REF-' || replace(p_txn_id::text, '-', '');
  select * into v_existing from public.transactions
   where user_id = v_orig.user_id and reference_id = v_ref;
  if found then return v_existing; end if;

  select * into v_wallet from public.wallets
   where id = v_orig.wallet_id for update;
  if not found then
    raise exception 'Wallet not found' using errcode = 'P0002';
  end if;

  insert into public.transactions
    (wallet_id, user_id, transaction_type, direction, amount, category_id,
     merchant_name, note, payment_method, reference_id, idempotency_key,
     status, balance_after)
  values
    (v_wallet.id, v_orig.user_id, 'refund', 'credit', v_orig.amount, v_orig.category_id,
     coalesce(v_orig.merchant_name, 'Refund'), p_reason,
     v_orig.payment_method, v_ref, v_ref,
     'completed', v_wallet.balance + v_orig.amount)
  returning * into v_refund;

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.wallets
     set balance = v_wallet.balance + v_orig.amount,
         updated_at = now()
   where id = v_wallet.id;
  perform set_config('app.bypass_row_guard', 'off', true);

  return v_refund;
end;
$$;
revoke all on function public.refund_transaction(uuid, text) from public, authenticated, anon;
grant execute on function public.refund_transaction(uuid, text) to service_role;

create or replace function public.adjust_wallet(
  p_user_id uuid,
  p_amount numeric,
  p_reason text,
  p_reference text
) returns public.transactions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_wallet public.wallets%rowtype;
  v_existing public.transactions%rowtype;
  v_txn public.transactions%rowtype;
  v_dir txn_direction;
  v_new_balance numeric;
begin
  if p_user_id is null then
    raise exception 'User required' using errcode = '22004';
  end if;
  if p_amount is null or p_amount = 0 then
    raise exception 'Non-zero adjustment amount required' using errcode = '22003';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'Reason required' using errcode = '22004';
  end if;
  if p_reference is null or length(trim(p_reference)) = 0 then
    raise exception 'Reference required' using errcode = '22004';
  end if;

  select * into v_wallet from public.wallets
   where user_id = p_user_id for update;
  if not found then
    raise exception 'Wallet not found' using errcode = 'P0002';
  end if;

  select * into v_existing from public.transactions
   where user_id = p_user_id and reference_id = p_reference;
  if found then return v_existing; end if;

  v_new_balance := v_wallet.balance + p_amount;
  if v_new_balance < 0 then
    raise exception 'Insufficient balance for negative adjustment'
      using errcode = 'P0001', hint = 'INSUFFICIENT_FUNDS';
  end if;

  v_dir := case when p_amount > 0 then 'credit'::txn_direction else 'debit'::txn_direction end;

  insert into public.transactions
    (wallet_id, user_id, transaction_type, direction, amount,
     merchant_name, note, payment_method, reference_id, idempotency_key,
     status, balance_after)
  values
    (v_wallet.id, p_user_id, 'adjustment', v_dir, abs(p_amount),
     'Support Adjustment', p_reason, 'other', p_reference, p_reference,
     'completed', v_new_balance)
  returning * into v_txn;

  perform set_config('app.bypass_row_guard', 'on', true);
  update public.wallets
     set balance = v_new_balance,
         updated_at = now()
   where id = v_wallet.id;
  perform set_config('app.bypass_row_guard', 'off', true);

  return v_txn;
end;
$$;
revoke all on function public.adjust_wallet(uuid, numeric, text, text) from public, authenticated, anon;
grant execute on function public.adjust_wallet(uuid, numeric, text, text) to service_role;
