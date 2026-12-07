-- 022_ledger_safety.sql — Phase 0/1 ledger integrity & recipient resolution.
--
-- Fixes:
--   C1: Remove direct INSERT/UPDATE policies on public.wallets; provision
--       wallets via auth.users trigger and revoke direct client writes.
--   C2: Enforce no-overdraft inside create_payment (after idempotent-replay
--       check), remove greatest(..., 0) clamping, and add balance >= 0 CHECK.
--   C3: Add SECURITY DEFINER resolve_recipient(p_user_id uuid) returning only
--       minimal public recipient identity for users with an active wallet.

-- ---------- C1: Lock down wallets RLS + auto-provision via trigger ----------
drop policy if exists p_wallets_insert on public.wallets;
drop policy if exists p_wallets_update on public.wallets;
revoke insert, update, delete on public.wallets from authenticated, anon;

create or replace function public.handle_new_user_wallet()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.wallets (user_id, currency, balance, status)
  values (new.id, 'INR', 0, 'active')
  on conflict (user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_wallet on auth.users;
create trigger on_auth_user_created_wallet
  after insert on auth.users
  for each row execute function public.handle_new_user_wallet();

insert into public.wallets (user_id, currency, balance, status)
select id, 'INR', 0, 'active'
from auth.users u
where not exists (
  select 1 from public.wallets w where w.user_id = u.id
)
on conflict (user_id) do nothing;

-- ---------- C2: No overdraft in create_payment + balance >= 0 CHECK ---------
alter table public.wallets
  drop constraint if exists wallets_balance_nonneg;
alter table public.wallets
  add constraint wallets_balance_nonneg check (balance >= 0);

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

  -- Idempotent replay first (a safe retry must return the original row).
  select * into v_existing from public.transactions
   where user_id = v_uid and reference_id = p_reference;
  if found then return v_existing; end if;

  -- Enforce sufficient funds before inserting a ledger row.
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

-- ---------- C3: Server-side recipient resolution (no phone/email leak) ------
create or replace function public.resolve_recipient(p_user_id uuid)
returns table (
  user_id uuid,
  display_name text,
  avatar_url text
)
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
  if p_user_id is null then
    return;
  end if;
  return query
    select p.user_id, p.full_name, p.avatar_url
    from public.profiles p
    join public.wallets w on w.user_id = p.user_id
    where p.user_id = p_user_id
      and w.status = 'active'
    limit 1;
end;
$$;
revoke all on function public.resolve_recipient(uuid) from public;
grant execute on function public.resolve_recipient(uuid) to authenticated;
