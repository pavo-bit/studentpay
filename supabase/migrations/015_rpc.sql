-- 015_rpc.sql — trusted financial operations. Flutter calls these; it must
-- NEVER UPDATE wallets/transactions/goals balances directly.
-- All functions run as the authenticated caller (security invoker) and
-- validate ownership + amounts inside a single DB transaction.

-- create_payment: idempotent closed-loop payment record.
create or replace function public.create_payment(
  p_merchant text, p_amount numeric, p_reference text,
  p_category text default 'Other'
) returns public.transactions
language plpgsql security invoker set search_path = public as $$
declare
  v_wallet public.wallets%rowtype;
  v_existing public.transactions%rowtype;
  v_cat uuid;
  v_txn public.transactions%rowtype;
begin
  if p_amount is null or p_amount <= 0 then
    raise exception 'Invalid amount' using errcode = '22003';
  end if;
  if p_reference is null or length(trim(p_reference)) = 0 then
    raise exception 'Reference required' using errcode = '22004';
  end if;

  select * into v_wallet from public.wallets where user_id = auth.uid();
  if not found then
    insert into public.wallets (user_id, currency, balance, status)
    values (auth.uid(), 'INR', 0, 'active') returning * into v_wallet;
  end if;

  select * into v_existing from public.transactions
   where user_id = auth.uid() and reference_id = p_reference;
  if found then return v_existing; end if; -- idempotent replay

  select id into v_cat from public.transaction_categories
   where lower(name) = lower(coalesce(p_category, 'Other')) limit 1;

  insert into public.transactions
    (wallet_id, user_id, transaction_type, direction, amount, category_id,
     merchant_name, payment_method, reference_id, idempotency_key,
     status, balance_after)
  values
    (v_wallet.id, auth.uid(), 'payment', 'debit', p_amount, v_cat,
     p_merchant, 'student_pay', p_reference, p_reference,
     'completed', greatest(v_wallet.balance - p_amount, 0))
  returning * into v_txn;

  update public.wallets set balance = greatest(balance - p_amount, 0),
    updated_at = now() where id = v_wallet.id;

  return v_txn;
end;
$$;

-- add_goal_contribution: validates ownership, records contribution, advances
-- current_amount atomically, returns authoritative goal.
create or replace function public.add_goal_contribution(
  p_goal_id uuid, p_amount numeric, p_note text default null
) returns public.savings_goals
language plpgsql security invoker set search_path = public as $$
declare
  v_goal public.savings_goals%rowtype;
begin
  if p_amount is null or p_amount <= 0 then
    raise exception 'Invalid amount' using errcode = '22003';
  end if;
  select * into v_goal from public.savings_goals
   where id = p_goal_id and user_id = auth.uid();
  if not found then
    raise exception 'Goal not found or access denied' using errcode = '42501';
  end if;

  insert into public.goal_contributions (goal_id, user_id, amount, note)
  values (p_goal_id, auth.uid(), p_amount, p_note);

  update public.savings_goals
     set current_amount = least(current_amount + p_amount, target_amount),
         updated_at = now()
   where id = p_goal_id returning * into v_goal;
  return v_goal;
end;
$$;

-- create_group_expense: validates caller membership and that
-- sum(shares) = total, then inserts expense + splits + derived debts.
create or replace function public.create_group_expense(
  p_group_id uuid, p_total numeric, p_description text, p_splits jsonb
) returns public.group_expenses
language plpgsql security invoker set search_path = public as $$
declare
  v_sum numeric := 0;
  v_item jsonb;
  v_expense public.group_expenses%rowtype;
begin
  if not public.is_group_member(p_group_id) then
    raise exception 'Not a group member' using errcode = '42501';
  end if;
  if p_total is null or p_total <= 0 then
    raise exception 'Invalid total' using errcode = '22003';
  end if;
  for v_item in select * from jsonb_array_elements(p_splits) loop
    v_sum := v_sum + coalesce((v_item->>'share')::numeric, 0);
  end loop;
  if abs(v_sum - p_total) > 0.01 then
    raise exception 'Split shares must sum to total' using errcode = '22003';
  end if;

  insert into public.group_expenses (group_id, paid_by, total_amount, description)
  values (p_group_id, auth.uid(), p_total, p_description)
  returning * into v_expense;

  for v_item in select * from jsonb_array_elements(p_splits) loop
    insert into public.expense_splits (expense_id, user_id, share_amount)
    values (v_expense.id, (v_item->>'user_id')::uuid,
            (v_item->>'share')::numeric);
    if (v_item->>'user_id')::uuid <> auth.uid() then
      insert into public.debts (creditor_id, debtor_id, amount,
        source_type, source_id, status)
      values (auth.uid(), (v_item->>'user_id')::uuid,
        (v_item->>'share')::numeric, 'group_expense', v_expense.id, 'open');
    end if;
  end loop;
  return v_expense;
end;
$$;

-- settle_debt: only payer or receiver may settle; marks debt settled and
-- writes an auditable settlement row.
create or replace function public.settle_debt(p_debt_id uuid)
returns public.settlements
language plpgsql security invoker set search_path = public as $$
declare
  v_debt public.debts%rowtype;
  v_settle public.settlements%rowtype;
begin
  select * into v_debt from public.debts where id = p_debt_id;
  if not found then
    raise exception 'Debt not found' using errcode = 'P0002';
  end if;
  if auth.uid() <> v_debt.creditor_id and auth.uid() <> v_debt.debtor_id then
    raise exception 'Access denied' using errcode = '42501';
  end if;
  if v_debt.status <> 'open' then
    raise exception 'Debt is not open' using errcode = '22000';
  end if;

  update public.debts set status = 'settled', updated_at = now()
   where id = p_debt_id;

  insert into public.settlements
    (debt_id, payer_id, receiver_id, amount, status, reference_id)
  values (p_debt_id, v_debt.debtor_id, v_debt.creditor_id, v_debt.amount,
    'completed', 'STL-' || replace(p_debt_id::text, '-', ''))
  returning * into v_settle;
  return v_settle;
end;
$$;
