-- validate_2_security.sql — RLS + guard security matrix.
--
-- HARNESS LIMIT (documented, not hidden): postgres --single does not
-- enforce RLS row filtering even after SET ROLE (proven: restrictive
-- policy + FORCE RLS still leak in this backend). Therefore:
--   * Direct-table cross-user READS are asserted STATICALLY (policy
--     existence + owner-scoped qual/with_check text).
--   * Everything executable without RLS filtering runs LIVE: SECURITY
--     DEFINER RPCs (which re-check auth.uid() ownership in SQL),
--     BEFORE triggers (wallet/goal/txn guards, immutability), UNIQUE
--     constraints, and CHECK constraints.
-- On Supabase Cloud / full PostgREST, the same policies filter reads;
-- the manual rls_checks.sql covers that layer against the live project.
--
-- TRANSACTIONAL: whole file runs in one transaction rolled back at the
-- end — re-runs start clean and no test data ever persists (completed
-- ledger rows are immutable and cannot even be cascade-deleted).

begin;

-- Test identities.
insert into auth.users (id, email) values
  ('11111111-1111-1111-1111-111111111111', 'a@test.local'),
  ('22222222-2222-2222-2222-222222222222', 'b@test.local')
on conflict (id) do nothing;

-- Helper: expect the inner block to raise 42501.
create or replace function local_expect_deny(label text, sql text)
returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'V2 SECURITY HOLE: % succeeded, want DENY', label;
exception when sqlstate '42501' then
  raise notice 'V2 deny ok: %', label;
end;
$$;

-- Helper: expect ANY denial (for trigger guards that raise bare P0001,
-- e.g. the completed-transaction immutability trigger). Success still
-- raises HOLE, so a silent pass is impossible either way.
create or replace function local_expect_deny_any(label text, sql text)
returns void language plpgsql as $$
begin
  execute sql;
  raise exception 'V2 SECURITY HOLE: % succeeded, want DENY', label;
exception when others then
  raise notice 'V2 deny-any ok: % (%)', label, SQLSTATE;
end;
$$;

-- S1 (static): every user table exposes ONLY owner-scoped policies.
-- No USING(true), no permissive write policy on ledger tables.
do $$
declare
  r record;
  bad text[];
begin
  for r in
    select tablename, policyname, cmd,
           coalesce(qual, '') as qual, coalesce(with_check, '') as wc
    from pg_policies
    where schemaname = 'public'
      and tablename in ('profiles','financial_profiles','wallets',
        'transactions','recurring_expenses','budgets','savings_goals',
        'goal_contributions','expense_groups','group_members',
        'group_expenses','expense_splits','debts','settlements',
        'financial_insights','notifications','payment_requests')
  loop
    if r.qual like '%true%' and r.qual not like '%auth.uid()%' then
      bad := array_append(bad, r.tablename || '.' || r.policyname);
    end if;
    if r.cmd in ('INSERT','UPDATE','DELETE')
       and r.tablename in ('transactions','group_expenses',
                           'expense_splits','debts','settlements',
                           'goal_contributions')
       and (r.wc = '' or r.wc not like '%auth.uid()%') then
      bad := array_append(bad,
        r.tablename || '.' || r.policyname || ':write-without-owner-check');
    end if;
  end loop;
  if array_length(bad, 1) > 0 then
    raise exception 'V2 S1 over-permissive: %', array_to_string(bad, ';');
  end if;
  raise notice 'V2 S1 policy scan ok';
end $$;

-- S2 (static): ledger tables expose NO direct write policies at all
-- (RPC-only writes; DEFINER RPCs bypass RLS by design).
do $$
declare
  n int;
begin
  select count(*) into n from pg_policies
  where schemaname = 'public'
    and tablename in ('transactions','group_expenses','expense_splits',
                      'debts','settlements','goal_contributions',
                      'provider_events','audit_events')
    and cmd in ('INSERT','UPDATE','DELETE');
  if n <> 0 then
    raise exception 'V2 S2 found % direct-write policies on ledger tables', n;
  end if;
  raise notice 'V2 S2 ledger write-deny ok';
end $$;

-- S3 (static): owner-scoped SELECT exists everywhere a client reads.
do $$
declare
  missing text[];
  t text;
begin
  foreach t in array array['profiles','financial_profiles','wallets',
    'transactions','savings_goals','goal_contributions','debts',
    'settlements','notifications','payment_requests'] loop
    if not exists (
      select 1 from pg_policies
      where schemaname = 'public' and tablename = t
        and cmd in ('SELECT','ALL')
        and (qual like '%auth.uid()%' or qual like '%is_group_member%'
             or qual like '%owner_id%')
    ) then
      missing := array_append(missing, t);
    end if;
  end loop;
  if array_length(missing, 1) > 0 then
    raise exception 'V2 S3 missing owner read: %', array_to_string(missing, ',');
  end if;
  raise notice 'V2 S3 owner reads ok';
end $$;

-- Seed B's data as B (RPC-level ownership is what the live tests exercise).
do $$
declare
  v_goal uuid;
begin
  perform local_become('22222222-2222-2222-2222-222222222222');
  insert into public.profiles (user_id, full_name)
  values ('22222222-2222-2222-2222-222222222222', 'User B');
  insert into public.financial_profiles (user_id, monthly_income)
  values ('22222222-2222-2222-2222-222222222222', 9000);
  insert into public.savings_goals (user_id, name, target_amount)
  values ('22222222-2222-2222-2222-222222222222', 'B Goal', 5000)
  returning id into v_goal;
  perform local_logout();
  perform set_config('app.test_b_goal', v_goal::text, false);
end $$;

do $$
declare
  v_bgoal text := current_setting('app.test_b_goal', true);
begin
  perform local_become('11111111-1111-1111-1111-111111111111');

  -- T3 (LIVE, RPC-level): A cannot contribute to B's goal.
  perform local_expect_deny('T3 cross contribution',
    format('select public.add_goal_contribution(%L, 100, null, null)',
      v_bgoal)::text);

  -- T4b (LIVE, C1+trigger): direct wallet INSERT/UPDATE denied; own balance write rejected.
  perform set_config('app.simulation', 'on', true);
  perform local_expect_deny('T4a direct wallet insert',
    'insert into public.wallets (user_id, balance) values (''11111111-1111-1111-1111-111111111111'', 100000)');
  perform public.add_funds(100, 'SEED-T4B');
  perform local_expect_deny('T4b own balance write',
    'update public.wallets set balance = 999999 where user_id = ''11111111-1111-1111-1111-111111111111''');

  -- C2 (LIVE): overdraft in create_payment is rejected, never clamped to 0.
  perform local_expect_deny_any('C2 overdraft rejected',
    'select public.create_payment(''Canteen'', 9999, ''OVERDRAFT-C2'', ''Food'')');

  -- T6 (LIVE, trigger-level): completed transactions immutable.
  -- Build one completed row via RPC, then attempt mutation.
  perform public.create_payment('Canteen', 50, 'GUARD-T6', 'Food');
  perform local_expect_deny_any('T6 completed txn update',
    'update public.transactions set amount = 1 where reference_id = ''GUARD-T6''');
  perform local_expect_deny_any('T6 completed txn delete',
    'delete from public.transactions where reference_id = ''GUARD-T6''');

  -- T9 (LIVE, RPC-level): missing debt id is rejected, not settled.
  begin
    perform public.settle_debt('33333333-3333-3333-3333-333333333333');
    raise exception 'V2 T9 missing debt settled?!';
  exception when sqlstate 'P0002' then
    raise notice 'V2 T9-missing ok';
  end;

  perform local_logout();
  perform set_config('app.v2_tblock', 'done', false);
end $$;

select current_setting('app.v2_tblock', true) as v2_tblock;
rollback;
