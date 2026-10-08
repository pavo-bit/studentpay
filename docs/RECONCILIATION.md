# RECONCILIATION — Studentpe

- `reconcile_ledger(since)` — own-ledger integrity (caller-scoped, read-only).
- `reconcile_provider_ledger(since)` — provider↔ledger agreement: P1
  succeeded-events-without-ledger, P2 ledger-rows-without-provider-confirm
  (reference-linked since 021; the old `payment_method='provider'` predicate
  threw an enum error and is gone), P3 amount mismatches.
- Checks: `supabase/tests/reconcile_checks.sql` (local PASS). Live run
  against provider-originated events: UNTESTED (BLOCKED — no provider).
- Rule: reconciliation reports; repair is always an explicit audited
  follow-up, never silent. No unresolved silent drift is acceptable at pilot.
