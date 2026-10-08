# PAYMENTS — Studentpe

Architecture (do not redesign; verified locally, provider integration BLOCKED):

```text
PaymentService → PaymentGateway (Simulated | EdgeProviderAdapter | real adapter TBD)
  → PaymentIntentJournal (durable, same-key replay, never a fresh payment)
  → Supabase RPC (create_payment / request_money / mark_request_paid / settle_debt)
  → provider_events → reconcile_provider_ledger
```

- Money movement in production must come from PostgreSQL RPCs + verified
  provider events + server reconciliation. Flutter never declares success.
- `SimulatedPaymentGateway` is dev/test-only; binding it under
  `APP_ENV=production` throws (fail-closed).
- Recovery: `recoverUnresolved()` replays the SAME idempotency key after
  restart/crash. 25 recovery tests + transport-failure QA tests pass.
- Migration 021 fixed `mark_request_paid` (guard blocked the RPC's own write;
  now bypass-flagged like the other RPCs). Proof query:
  `supabase/tests/local/verify_021_applied.sql`.

## To go live (all BLOCKED — CREDENTIAL REQUIRED)

1. Select provider (Indian student flow; UPI-capable sandbox). Selection is
   ambiguous → human decision required, do not silently pick one.
2. Implement the adapter behind the existing `PaymentGateway` interface only.
3. Sandbox matrix §5 (create/pending/success/fail/cancel/dupe/idempotency/
   timeout/recovery) with provider-originated events, never simulation.
