# Supabase backend — Studentpe

## Apply migrations
Run each file in `supabase/migrations/` **in numeric order** in the Supabase
dashboard → SQL editor (or `supabase db push` if the CLI is linked):

```
001_extensions → 002_enums → 003_profiles → 004_financial_profiles →
005_wallets → 006_transactions → 007_categories_seed →
008_budgets_recurring → 009_goals → 010_expense_groups →
011_debts_settlements → 012_insights_notifications → 013_indexes →
014_rls → 015_rpc → 016_storage → 017_profile_prefs → 018_hardening →
019_audit_reconcile → 020_provider_webhooks → 021_validation_fixes
```

Migration 018 converts the financial RPCs to SECURITY DEFINER (ledger
writes have no direct RLS policies, so only the RPCs can mutate financial
state), adds `add_funds` / `request_money` / `add_group_member`, guard
triggers, idempotency constraints, and the `payment_requests` table.

Migration 019 adds the immutable `audit_events` trail (trigger-written,
owner-readable, no direct writes), the recipient-confirmed
`mark_request_paid` RPC, and the read-only `reconcile_ledger` RPC.

Migration 020 adds provider webhook intake: the `provider_events` table
(deny-by-default, edge-service-role writes via `ingest_provider_event`
with replay protection and forward-only status merge) plus the read-only
`reconcile_provider_ledger` RPC for provider↔ledger agreement checks.

Migration 021 fixes two defects proven by the local validation harness
(see `supabase/tests/local/`): `mark_request_paid` now sets
`app.bypass_row_guard` for its own audited write (previously the guard
trigger rejected the RPC's own status change, so a request could never be
settled), and reconciliation check P2 no longer compares `payment_method`
against a `'provider'` label that does not exist in the `payment_method`
enum (it now links ledger rows to provider events by reference).
Additive and re-runnable; no history is rewritten.

## Reproducible local validation (no cloud project touched)

```powershell
# full pipeline: throwaway PostgreSQL cluster rebuilt from the migration
# chain, then every SQL check + the Edge Function HTTP suite
powershell -ExecutionPolicy Bypass -File supabase/tests/local/run_local_validation.ps1

# SQL only, against the cluster already built at E:\pgdata
powershell -ExecutionPolicy Bypass -File supabase/tests/local/run_local_validation.ps1 -SkipDb
```

`run_local_validation.ps1` requires PostgreSQL 16 binaries and Python; it
never connects to a remote host. `supabase/tests/local/000_shim_supabase.sql`
provides the minimal `auth.*` / `storage.*` stand-ins the migration chain
needs on stock PostgreSQL, plus `local_become()` / `local_logout()` to switch
the acting user. Known harness limit: `postgres --single` does not enforce
RLS row filtering even after `SET ROLE`, so cross-user read isolation is
asserted statically from `pg_policies` (see the header of
`validate_2_security.sql`); everything enforced in SQL — SECURITY DEFINER
RPCs, guard triggers, unique/check constraints — is executed live. The
live RLS behaviour is covered by `supabase/tests/rls_checks.sql` against
the real project.

## Environments

```bash
# development (default) / local
flutter run
# staging (sandbox providers)
flutter run --dart-define=APP_ENV=staging \
  --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
# production (simulation hard-forbidden, throws at startup if bound)
flutter run --dart-define=APP_ENV=production --dart-define=...
```

Provider secrets (`PROVIDER_WEBHOOK_SECRET`, `SUPABASE_SERVICE_ROLE_KEY`)
live ONLY in Edge Function secrets — never in Flutter, never committed.
Deploy the webhook edge function with
`supabase functions deploy payments-webhook` (JWT verification is disabled
for it in `supabase/config.toml`, because the payment provider authenticates
by HMAC signature rather than a Supabase JWT).

## Run the app
```bash
flutter run --dart-define=SUPABASE_URL=https://xyz.supabase.co \
            --dart-define=SUPABASE_ANON_KEY=<publishable-key>
```
Only the publishable key ships in Flutter. The secret key stays server-side
(Edge Functions / dashboard) and must never be committed.

## Security checks (run after migrating)
Execute `supabase/tests/rls_checks.sql` notes manually with two test users
(A and B) to verify: cross-user reads blocked, wallet/txn immutability,
idempotent replay, group isolation, and unauthenticated denial.
`supabase/tests/hardening_checks.sql` extends the list for migration 018
(RPC-only ledger, guard triggers, payment requests, idempotent settlement,
goal auto-complete). Both files are checklists with automated
`DO ... RAISE EXCEPTION` assertions where a single session can verify them;
tests needing two distinct users are marked manual.
