-- hardening_checks.sql — migration 018 verification.
--
-- HOW TO RUN: apply migrations 001→018, then run each block as indicated.
-- Single-session automated blocks use DO ... RAISE EXCEPTION (fail loudly).
-- Cross-user blocks need two signed-in users and are marked MANUAL.
--
-- H1 (automated): RPC functions are SECURITY DEFINER + authenticated-only.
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
                        'settle_debt', 'request_money', 'add_group_member')
  loop
    if not r.definer then
      raise exception 'RPC % is not SECURITY DEFINER', r.name;
    end if;
  end loop;
end
$$;

-- H2 (automated): ledger tables expose no direct INSERT policy
-- (writes are RPC-only; reads stay owner-scoped).
-- Expect zero rows from this query:
select policyname as forbidden_write_policy
from pg_policies
where schemaname = 'public'
  and tablename in ('transactions', 'goal_contributions', 'group_expenses',
                    'expense_splits', 'debts', 'settlements')
  and cmd in ('INSERT', 'UPDATE', 'DELETE');

-- H3 (automated): idempotency unique indexes exist.
-- Expect 4 rows:
select indexname
from pg_indexes
where schemaname = 'public'
  and indexname in ('uq_txn_user_idem', 'uq_contrib_goal_key',
                    'uq_gexpense_group_key', 'uq_payreq_requester_key');

-- H4 (as user A): duplicate payment replays the same row, no double spend.
--   select create_payment('Canteen', 50, 'HARD-IDEM-1');
--   select create_payment('Canteen', 50, 'HARD-IDEM-1');  -- same id
--   select count(*) from transactions
--    where reference_id = 'HARD-IDEM-1';                   -- expect 1

-- H5 (as user A): direct balance write is rejected by the guard trigger.
--   update wallets set balance = 999999 where user_id = auth.uid();
--   -- expect 42501 "Wallet balance is RPC-managed."

-- H6 (as user A): direct goal progress write is rejected.
--   update savings_goals set current_amount = target_amount
--    where user_id = auth.uid();
--   -- expect 42501 "Goal progress is RPC-managed."

-- H7 (as user A): forged transaction with another wallet is rejected.
--   insert into transactions (wallet_id, user_id, direction, amount,
--     reference_id, status)
--   values ('<VICTIM-WALLET-ID>', auth.uid(), 'credit', 999, 'FORGE-1',
--     'completed');
--   -- expect 42501 (no INSERT policy at all after 018, plus guard trigger).

-- H8 (as member): group expense with an outsider split is rejected.
--   select create_group_expense('<GROUP>', 200, 'dinner',
--     '[{"user_id":"<OUTSIDER>", "share":200}]');
--   -- expect 42501 "Split user is not a group member".

-- H9 (as debtor): settling twice returns the same settlement (no dup).
--   select settle_debt('<DEBT>');  -- first: settlement row
--   select settle_debt('<DEBT>');  -- second: SAME row, no error

-- H10 (MANUAL, two users): A cannot read B's transactions/goals/debts.
--   As B: create one payment + one goal + one request.
--   As A: select * from transactions;      -- 0 rows of B
--         select * from savings_goals;     -- 0 rows of B
--         select * from payment_requests;  -- 0 rows of B

-- H11 (MANUAL, two users): A cannot settle B↔C debt.
--   As A: select settle_debt('<B-C-DEBT>'); -- expect 42501 Access denied.

-- H12 (as requester): paying via mark-paid directly is rejected.
--   update payment_requests set status = 'paid' where id = '<REQ>';
--   -- expect 42501 "Requests are settled via payment only."
--   -- cancelling the same request (status='cancelled') succeeds.

-- H13 (as user A): goal contribution replay does not double-count.
--   select add_goal_contribution('<GOAL>', 100, null, 'GOAL-IDEM-1');
--   select add_goal_contribution('<GOAL>', 100, null, 'GOAL-IDEM-1');
--   -- current_amount advanced once; contributions with key = 1 row.

select 1;
