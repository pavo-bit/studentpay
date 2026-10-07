-- validate_1_schema.sql — structural inventory. Fails loudly on any gap.
-- Run as superuser after migrations 000(shim)+001..020.

do $$
declare
  v_missing text[];
  t text;
  expected text[] := array[
    'profiles','financial_profiles','wallets','transactions',
    'transaction_categories','recurring_expenses','budgets',
    'savings_goals','goal_contributions','expense_groups','group_members',
    'group_expenses','expense_splits','debts','settlements',
    'financial_insights','notifications','payment_requests',
    'audit_events','provider_events'
  ];
begin
  foreach t in array expected loop
    if to_regclass('public.' || t) is null then
      v_missing := array_append(v_missing, t);
    end if;
  end loop;
  if array_length(v_missing, 1) > 0 then
    raise exception 'V1 missing tables: %', array_to_string(v_missing, ',');
  end if;
  raise notice 'V1 tables OK (20/20)';
end $$;

-- RLS enabled on every user-owned table (policies existing is NOT enough).
do $$
declare
  v_off text[];
  r record;
begin
  for r in
    select tablename from pg_tables
    where schemaname = 'public'
      and tablename in ('profiles','financial_profiles','wallets',
        'transactions','transaction_categories','recurring_expenses',
        'budgets','savings_goals','goal_contributions','expense_groups',
        'group_members','group_expenses','expense_splits','debts',
        'settlements','financial_insights','notifications',
        'payment_requests','audit_events','provider_events')
  loop
    if not exists (
      select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relname = r.tablename
        and c.relrowsecurity
    ) then
      v_off := array_append(v_off, r.tablename);
    end if;
  end loop;
  if array_length(v_off, 1) > 0 then
    raise exception 'V1 RLS disabled on: %', array_to_string(v_off, ',');
  end if;
  raise notice 'V1 RLS enabled on all user tables';
end $$;

-- Required RPC signatures present.
do $$
declare
  sigs text[] := array[
    'public.create_payment(text,numeric,text,text)',
    'public.add_funds(numeric,text)',
    'public.add_goal_contribution(uuid,numeric,text,text)',
    'public.create_group_expense(uuid,numeric,text,jsonb,text)',
    'public.settle_debt(uuid)',
    'public.request_money(uuid,numeric,text,text)',
    'public.add_group_member(uuid,uuid)',
    'public.mark_request_paid(uuid)',
    'public.reconcile_ledger(timestamptz)',
    'public.ingest_provider_event(text,text,text,text,text,numeric,text,timestamptz,jsonb)',
    'public.reconcile_provider_ledger(timestamptz)'
  ];
  s text;
begin
  foreach s in array sigs loop
    if to_regprocedure(s) is null then
      raise exception 'V1 missing RPC: %', s;
    end if;
  end loop;
  raise notice 'V1 RPC signatures OK (11/11)';
end $$;

-- Old insecure overloads must be gone (dropped in 018).
do $$
begin
  if to_regprocedure('public.add_goal_contribution(uuid,numeric,text)') is not null then
    raise exception 'V1 stale invoker add_goal_contribution/3 survives';
  end if;
  if to_regprocedure('public.create_group_expense(uuid,numeric,text,jsonb)') is not null then
    raise exception 'V1 stale invoker create_group_expense/4 survives';
  end if;
  raise notice 'V1 stale overloads gone';
end $$;

-- Hardened RPCs are SECURITY DEFINER.
do $$
declare
  r record;
begin
  for r in
    select p.proname as name, p.prosecdef as definer
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname in ('create_payment', 'add_funds',
        'add_goal_contribution', 'create_group_expense',
        'settle_debt', 'request_money', 'add_group_member',
        'mark_request_paid', 'ingest_provider_event')
  loop
    if not r.definer then
      raise exception 'V1 RPC % is not SECURITY DEFINER', r.name;
    end if;
  end loop;
  raise notice 'V1 RPCs are SECURITY DEFINER';
end $$;

-- Reconcile RPCs stay INVOKER (caller-scoped reads).
do $$
begin
  if (select prosecdef from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'reconcile_ledger') then
    raise exception 'V1 reconcile_ledger must be SECURITY INVOKER';
  end if;
  if (select prosecdef from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'reconcile_provider_ledger') then
    raise exception 'V1 reconcile_provider_ledger must be SECURITY INVOKER';
  end if;
  raise notice 'V1 reconcile RPCs are INVOKER';
end $$;

-- Key indexes present.
do $$
declare
  idx text[] := array[
    'uq_transactions_reference','uq_txn_user_idem','uq_contrib_goal_key',
    'uq_gexpense_group_key','uq_group_member','uq_expense_user',
    'uq_settlement_reference','uq_payreq_requester_key','uq_provider_event',
    'idx_txn_user_created','idx_goals_user','idx_debts_creditor',
    'idx_debts_debtor','chk_wallet_balance_nonneg'
  ];
  -- (constraints checked via pg_constraint below; indexes via pg_class)
  n text;
begin
  foreach n in array array[
    'uq_transactions_reference','uq_txn_user_idem','uq_contrib_goal_key',
    'uq_gexpense_group_key','uq_group_member','uq_expense_user',
    'uq_settlement_reference','uq_payreq_requester_key','uq_provider_event',
    'idx_txn_user_created','idx_goals_user','idx_debts_creditor',
    'idx_debts_debtor'] loop
    if not exists (
      select 1 from pg_class c join pg_namespace ns on ns.oid = c.relnamespace
      where ns.nspname = 'public' and c.relname = n) then
      raise exception 'V1 missing index/constraint object: %', n;
    end if;
  end loop;
  if not exists (
    select 1 from pg_constraint where conname = 'chk_wallet_balance_nonneg') then
    raise exception 'V1 missing chk_wallet_balance_nonneg';
  end if;
  raise notice 'V1 indexes+constraints OK';
end $$;

-- Guard + audit triggers present on ledger tables.
do $$
declare
  tg text[] := array[
    'trg_guard_wallet','trg_guard_goal','trg_guard_transaction',
    'trg_audit_transactions','trg_audit_debts','trg_audit_settlements',
    'trg_txn_immutable'
  ];
  n text;
begin
  foreach n in array tg loop
    if not exists (select 1 from pg_trigger where tgname = n) then
      raise exception 'V1 missing trigger: %', n;
    end if;
  end loop;
  raise notice 'V1 triggers OK';
end $$;

-- Categories seeded (10 rows).
do $$
declare
  c int;
begin
  select count(*) into c from public.transaction_categories;
  if c <> 10 then
    raise exception 'V1 categories seeded %, want 10', c;
  end if;
  raise notice 'V1 categories seeded (10)';
end $$;

-- Emulated Supabase default privileges are actually in force
-- (regression guard: without these, auth.uid() fails under test roles
-- and every cross-user check below is meaningless).
do $$
begin
  if not has_schema_privilege('authenticated', 'auth', 'USAGE') then
    raise exception 'V1 missing USAGE on auth schema for authenticated';
  end if;
  if not has_schema_privilege('authenticated', 'storage', 'USAGE') then
    raise exception 'V1 missing USAGE on storage schema for authenticated';
  end if;
  if not has_table_privilege('authenticated', 'public.profiles', 'SELECT,INSERT,UPDATE,DELETE') then
    raise exception 'V1 missing table grants on profiles for authenticated';
  end if;
  raise notice 'V1 default grants OK';
end $$;

select 'VALIDATE_1_DONE' as done;
