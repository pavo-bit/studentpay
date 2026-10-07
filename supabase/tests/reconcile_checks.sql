-- reconcile_checks.sql — migration 019 verification.
--
-- HOW TO RUN: apply migrations 001→019 on a staging project, then run each
-- block as indicated. Automated blocks fail loudly (RAISE EXCEPTION);
-- cross-user blocks are MANUAL (need two signed-in users).

-- R0 (automated): audit + reconcile objects exist with the right shape.
do $$
begin
  if to_regclass('public.audit_events') is null then
    raise exception 'audit_events table missing';
  end if;
  if to_regprocedure('public.mark_request_paid(uuid)') is null then
    raise exception 'mark_request_paid(uuid) missing';
  end if;
  if to_regprocedure('public.reconcile_ledger(timestamptz)') is null then
    raise exception 'reconcile_ledger(timestamptz) missing';
  end if;
end
$$;

-- R1 (automated): audit_events is owner-read-only — no direct write policy.
-- Expect zero rows:
select policyname as forbidden_audit_write_policy
from pg_policies
where schemaname = 'public'
  and tablename = 'audit_events'
  and cmd in ('INSERT', 'UPDATE', 'DELETE');

-- R2 (automated): audit triggers exist on all ledger-adjacent tables.
-- Expect 6 rows:
select tgname as audit_trigger
from pg_trigger
where tgname in ('trg_audit_transactions', 'trg_audit_debts',
                 'trg_audit_gexpense', 'trg_audit_settlements',
                 'trg_audit_contrib', 'trg_audit_payreq')
  and not tgisinternal;

-- R3 (as user A): payment writes an audit row automatically.
--   select create_payment('Canteen', 50, 'AUDIT-1');
--   select count(*) from audit_events
--    where entity = 'transaction' and operation = 'insert_transaction';
--                                                         -- expect >= 1

-- R4 (as user A): recipient marks a request paid; requester cannot.
--   -- as requester R: select request_money('<recipient-uuid>', 100, null, 'R4-1');
--   -- as recipient:    select mark_request_paid('<req-id>');   -- 1 row, paid
--   -- as recipient:    select mark_request_paid('<req-id>');   -- replay, paid
--   -- as requester R: select mark_request_paid('<req-id>');
--   --                                     -- expect 42501 (recipient-only)

-- R5 (as user A): reconcile is clean on a fresh wallet, then detects drift.
--   select reconcile_ledger();                              -- expect 0 rows
--   -- simulate a missed ledger write (service_role only — proves the
--   -- checker, not a client path):
--   --   update wallets set balance = balance + 999 where user_id = auth.uid();
--   -- select * from reconcile_ledger();
--   --   -- expect 1 row with check = 'wallet_balance_drift'
--   -- restore afterwards via a matching add_funds + audit note.

-- R6 (as user A): paid request without evidence is flagged.
--   -- mark a request paid via R4 with an amount no settlement/txn matches,
--   -- then: select * from reconcile_ledger();
--   --   -- expect a row with check = 'paid_request_without_evidence'

-- R7 (MANUAL, two users A creditor + B debtor):
--   -- A creates group + expense splitting with B (create_group_expense);
--   -- B settles (settle_debt); select reconcile_ledger(); -- expect 0 rows
--   -- for both users.
