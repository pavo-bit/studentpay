# RUNBOOK — Studentpe operations

## Local validation (no cloud touched)

```powershell
powershell -ExecutionPolicy Bypass -File supabase/tests/local/run_local_validation.ps1
```

Expect 11/11 PASS (build + v1–v4 + 4 repo suites + deno check + W0–W8).
Full record: `supabase/tests/local/VALIDATION_RECORD.md`.

## Cloud deploy sequence (BLOCKED until credentials exist)

```bash
supabase login
supabase projects list            # confirm student_pay ref; STOP if ambiguous
supabase link --project-ref <REF>
supabase migration list           # fill reconciliation table in VALIDATION_RECORD.md
supabase db push --dry-run        # STOP on DROP/DELETE/TRUNCATE/RLS weakening
supabase db push                  # only if dry-run is clean; NEVER db reset --linked
```

Post-push proof (dashboard SQL editor, privileged role):

```sql
\i supabase/tests/local/verify_021_applied.sql   -- d1=t, d2=t
```

Then: two-account RLS checks (`supabase/tests/rls_checks.sql`), secrets
(`supabase secrets set PROVIDER_WEBHOOK_SECRET=…`), deploy
(`supabase functions deploy payments-webhook`), synthetic smoke
(`supabase/tests/local/edge/cloud_webhook_smoke.ps1 -Url …` — SYNTHETIC,
not provider-originated).

## INCIDENT RESPONSE (initial)

1. Suspected ledger drift → run `reconcile_ledger` + `reconcile_provider_ledger`;
   do NOT hand-edit financial rows. Repair = explicit audited RPC, never silent.
2. Suspected cross-user access → revoke/rotate keys, freeze deploys, reproduce
   with two test accounts; any confirmed leak is P0, pilot stops.
3. Webhook failures → check function logs for 401 (secret rotation?) vs 500
   (DB). 500s are retry-safe by idempotency design.
4. No staging restore has been demonstrated yet — see DISASTER_RECOVERY.md.

## DISASTER RECOVERY (UNVERIFIED — no restore demonstrated)

Supabase PITR/backups must be enabled on the project; RPO/RTO are whatever the
plan provides until measured. Required before pilot: restore to a staging
project, verify users/profiles/wallets/transactions/goals/splits/debts/
settlements/provider_events/audit state, re-run reconciliation, document
procedure + owner + timings here. Until that drill exists, backup readiness
is UNVERIFIED.
