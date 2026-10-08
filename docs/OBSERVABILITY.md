# OBSERVABILITY — Studentpe

## Exists today (VERIFIED by `qa_release_gate_test.dart` §12)

- Every payment lifecycle event carries `paymentId + source`; failure/audit
  events carry typed codes, never secrets.
- Agent traces flow through `InMemoryTraceSink` (bounded, `maxTraces`).
- Webhook handler returns typed decisions (`applied` / `ignored`) with HTTP
  status classes per failure mode (401/400/500), so provider retries and
  dashboards can distinguish auth vs parse vs DB failures.

## Not yet built (UNVERIFIED — needs infrastructure)

Server log aggregation, metric dashboards (auth/payment/webhook/reconcile
rates), and alert thresholds (payment-failure spike, webhook-failure spike,
reconcile mismatch, auth-failure spike, 5xx spike). Log rules when built:
correlation IDs yes; OTP/secrets/tokens/raw sensitive finance never.

## RECONCILIATION (see also `supabase/tests/reconcile_checks.sql`)

- `reconcile_ledger` (own ledger integrity) and `reconcile_provider_ledger`
  (provider↔ledger agreement) are read-only RPCs; repair is always explicit.
- Migration 021 fixed P2 (`invalid input value for enum payment_method` →
  reference-linked check, no enum dependency).
- Live reconciliation against provider-originated events: UNTESTED (BLOCKED).
