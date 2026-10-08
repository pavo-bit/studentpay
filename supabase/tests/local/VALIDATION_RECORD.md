# Frozen migration state — Studentpe Supabase backend

Validation record for the migration chain in `supabase/migrations/`. This file
is the hand-off artifact for the cloud phase: it states exactly what was
executed, what passed, what could **not** be proven locally, and what a human
must still do.

Reproduce everything below with:

```powershell
powershell -ExecutionPolicy Bypass -File supabase/tests/local/run_local_validation.ps1
```

## Deployment candidate

| Item | Value |
| --- | --- |
| Migration chain | `001_extensions.sql` … `021_validation_fixes.sql` (21 files, no gaps) |
| Latest migration | `021_validation_fixes.sql` |
| Chain fingerprint (SHA-256 over the `name<TAB>sha256` list) | `70533a427d3ddf76158846bcba532bb837b6cd60f1ca2205f9d1ef8b9d4f3cd9` |
| Git commit | `ef58cb5a6c748d074cfb97e53ea886a6d26a7bdf` (`Studentpe: validated local Supabase state (migrations 001-021)`) |
| Validated on | PostgreSQL 16.15 (disposable local cluster, `E:\pgdata`, rebuilt from zero) |
| Validated on (agent-side) | Windows 11, Deno 2.9.7 for the Edge Function, Flutter 3.47.1 / Dart 3.13.1 |
| Application regression | `flutter analyze` → No issues found; `flutter test` → 406/406 passed (exit 0, 0 failures), re-run after this commit's changes |

Per-file SHA-256 (the value `supabase db push` treats as the applied version):

```
001_extensions.sql          33c644a649494a5a05dd1fcd4db4862d9b8f244f820d7a5d05300901f5e50a32
002_enums.sql               006e843157553da146de2aff018505a8e1cdafda4aafc16efe0d9e73f3ea46e7
003_profiles.sql            93527afeade6d8b6304ab7fbbff99fdca9b80ea03a48d38f6a0d70a36217590c
004_financial_profiles.sql  81f48688319b21d2fb449354538a6e1490315fbf2ee2ca256cd6d035d27059e4
005_wallets.sql             38a8635bdff54f7d03c6ca8821fc64e9454b09ce44bf782a7ac7a3b81fa60d58
006_transactions.sql        30ad960fac578e1bd3cbf396d304ddcd2671c8de9dbb2c6763b36675eef08ed3
007_categories_seed.sql     ca828e957e8e080618fe11f666d16abb7a0ede358af8eecd3bd1d9c9d67aca02
008_budgets_recurring.sql   77fa7721cac07b066ba3ea36f4926b1f08c934fabd1669d72f85a538cd1c9b44
009_goals.sql               a14f5010f23eff07351e31c3ff6a16037c3f310cef1da0ec13d061d862d64575
010_expense_groups.sql      ddf070fa8d3047d7d8fcd7a054c3686ed91d1eff9b451e22435a4a8c00a68d9d
011_debts_settlements.sql   8ca85552f4bb51928c7250db49d86fed55c306326ea8e554f258e734256778fd
012_insights_notifications.sql f77983730294819afd06909717a215ca7ff0f42b86a56e562389bc65fa6ad2a4
013_indexes.sql             e6e57e9bc5398e945d12a8bf1a4daaa1d658c8f6e6a5bf81f63466c99fed8c53
014_rls.sql                 9df7b1504dbbe95661c194b7d6089383b06aab10ba8e099bd4aeda36e64bb5f0
015_rpc.sql                 cff7bacb0975c5c72a44cf1ab61053e5abdc5026328eb8f049975a6668f703b1
016_storage.sql             de8a35cd3dd6c39ea3c31960e0b063818949572a8a47fde4484c347dc919dd7d
017_profile_prefs.sql       47e079ed0b49c225e051f0bd7e7780fd3ff1a9c107498999f4366eb445f4d065
018_hardening.sql           2b49708d6b98c761b1be42271421ba83df4fde922e79e1e48329c72335d796c8
019_audit_reconcile.sql     e1e1ea0bc32e97851905cc277dbe62f04b61d6fa95be27ec94a3b1d3b6b87480
020_provider_webhooks.sql   16ff40a930de84a075c9d6620fa94f0389db1ffdadac4d58e5fa0319862b1d44
021_validation_fixes.sql    b6720e50fbf05a928034a3266a90f78171bd5d96deae5d2934451f18525864ae
```

## Result of `run_local_validation.ps1`

```
build: shim + migrations 001..021                PASS  errors=0
v1 schema/RLS/index/trigger inventory            PASS  errors=0  marker=True
v2 security: policies + guards + RPC authz       PASS  errors=0  marker=True
v3 RPC: idempotency, atomicity, states           PASS  errors=0  marker=True
v4 provider pipeline + reconciliation            PASS  errors=0  marker=True
repo hardening_checks.sql                        PASS  errors=0
repo reconcile_checks.sql                        PASS  errors=0
repo webhook_checks.sql                          PASS  errors=0
repo rls_checks.sql                              PASS  errors=0
edge: deno check (real std + supabase-js)        PASS
edge: W0-W8 webhook HTTP suite                   PASS  1 passed (13 steps) | 0 failed
```

The build row means the chain was applied to a cluster created by `initdb`
minutes earlier (no leftovers), in file order, with zero `ERROR:` lines.

## What each suite proves

| Suite | File | Proves |
| --- | --- | --- |
| Build | `build_db.ps1` | 001…021 execute in order from an empty cluster. |
| v1 | `validate_1_schema.sql` | 20/20 tables exist; RLS enabled on all of them; 11/11 RPC signatures present; the pre-018 `SECURITY INVOKER` overloads are gone; financial RPCs are `SECURITY DEFINER` and the two reconcile RPCs are `SECURITY INVOKER`; idempotency indexes/unique constraints and 7 guard/audit triggers exist; 10 seeded categories; emulated Supabase default grants are in force. |
| v2 | `validate_2_security.sql` | Static: no `USING (true)` policy, no direct write policy on any ledger table, owner-scoped read policy on every table the client reads. Live: cross-user goal contribution denied, direct wallet balance write denied by the guard trigger, completed transactions immutable on update **and** delete, missing debt cannot be settled. |
| v3 | `validate_3_rpc.sql` | `create_payment` idempotent (same row, one ledger entry); negative amount and blank reference rejected with the documented SQLSTATEs; goal contribution advances, clamps at target, auto-completes, rejects further writes and ignores replayed keys; group expense rejects a split sum that does not match the total, creates exactly 2 splits + 1 debt, and replays idempotently; `settle_debt` cannot double-settle; `request_money` + `mark_request_paid` are recipient-only and replay-safe; wallet balance never drifts from signed ledger math. |
| v4 | `validate_4_webhook.sql` | `ingest_provider_event` stores one row per `(provider, event_id)`; duplicate delivery returns the same row; a later terminal delivery promotes a `pending` row; `unknown` is never promoted; unknown status labels are rejected; `reconcile_provider_ledger` reports a succeeded provider event with no ledger row. |
| Edge | `edge/webhook_http_test.ts` | The real `payments-webhook/index.ts` handler over real HTTP: 405 on non-POST; 401 when the server secret, the signature header, or the signature value is missing/wrong (including a signature of a mutated body); 400 on malformed JSON; 200 `ignored` and **no** database write for stale (>15 min) and far-future events; 200 `applied` with the exact RPC arguments; duplicate redelivery forwards the identical dedupe key; unknown event type is forwarded verbatim with status `unknown` (never `succeeded`); out-of-order deliveries are forwarded untouched; a database failure yields 500 so the provider retries. |
| Repo suites | `supabase/tests/*.sql` | The pre-existing manual checklists (hardening, reconcile, webhook, RLS) still execute cleanly after 021. |

v2–v4 run inside a transaction that is rolled back, so they are re-runnable
and leave no test rows behind (completed ledger rows are immutable and cannot
even be cascade-deleted — which the suite relies on).

## Honest limits of this validation

These were **not** proven locally and must not be reported as verified:

1. **No real Supabase stack ran.** `supabase start` failed: the Docker Desktop
   engine cannot start because the `C:` volume is full (see the ops risk in the
   final report). The chain was therefore applied to a disposable stock
   PostgreSQL 16 cluster with `supabase/tests/local/000_shim_supabase.sql`
   providing `auth.users`, `auth.uid()`, `auth.role()`, `storage.buckets`,
   `storage.objects` and `storage.foldername()`.
2. **RLS row filtering is asserted statically, not executed.** The
   single-user backend used here does not apply RLS even after `SET ROLE`
   (reproduced with a probe table, with `FORCE ROW LEVEL SECURITY`, and with a
   role that has neither `SUPERUSER` nor `BYPASSRLS`). Every check that
   survives that limitation is executed for real instead: SECURITY DEFINER
   RPCs re-check `auth.uid()` ownership in SQL, guard triggers reject
   forbidden writes, and unique/check constraints reject duplicates. Live
   cross-user read isolation must still be confirmed against the real project
   with `supabase/tests/rls_checks.sql` and two test users.
3. **GoTrue, PostgREST, realtime and the hosted storage gateway were not
   exercised.** JWT issuance, the `Authorization` header path, and the storage
   service that applies the `storage.objects` policies from migration 016 are
   only represented by the shim.
4. **No cloud project was contacted.** The CLI cannot authenticate and the
   project is not linked; each read-only command was attempted and failed:

   | Command (read-only) | Result |
   | --- | --- |
   | `supabase --version` | `2.120.0` (works) |
   | `supabase projects list` | `AccessTokenRequiredError` |
   | `supabase migration list` | `ProjectRefNotLinkedError` |
   | `supabase db push --dry-run` | `ProjectRefNotLinkedError` |
   | `supabase functions list` | `AccessTokenRequiredError` |

   No `SUPABASE_ACCESS_TOKEN`, no `~/.supabase/access-token`, no
   `.env`/`.env.local` values, and no `*.supabase.co` URL anywhere in the
   repository: the project ref of `student_pay` is not recorded locally
   either. `supabase/config.toml` contains only `project_id = "student_pay"`,
   which is a local label, not proof of the linked cloud project. Nothing in
   the remote database was inspected, modified, or linked.
5. **The webhook's provider-facing contract is unproven.** HMAC-SHA256 over
   the raw body with a `x-signature` header was exercised against the
   handler, but agreement with a real provider's signing scheme, its replay
   semantics and its sandbox has not been tested — there is no provider
   account and no `PROVIDER_WEBHOOK_SECRET`.
6. **Live OTP/SMS was not exercised** (no SMS provider credentials), and the
   Agent LLM was not called against a real provider (no `AGENT_LLM_*`
   defines).

## Defects found and fixed by this validation

Both are recorded in `021_validation_fixes.sql` (additive, re-runnable, no
history rewritten, no constraint or policy weakened):

| # | Defect | Evidence | Fix |
| --- | --- | --- | --- |
| D1 | `mark_request_paid` could never settle a request: `trg_guard_payreq` rejects any transition to `paid`, and the RPC never set `app.bypass_row_guard`, unlike every other guarded writer. | v3 R7 raised `Requests are settled via payment only.` on the recipient's own confirmation. | The RPC now sets `app.bypass_row_guard='on'` for its own audited write and resets it to `'off'`, matching `create_payment` / `add_funds` / `settle_debt`. |
| D2 | `reconcile_provider_ledger` check P2 filtered `t.payment_method = 'provider'`, but the `payment_method` enum has no such label, so the function raised `invalid input value for enum payment_method: ""` instead of reporting anything. | v4 failed on the reconcile call; reproduced by reading the SQL. | P2 rewritten to link ledger rows to provider events by `reference_id`/`idempotency_key` and flag rows with no `succeeded` event — no enum dependency. (`ALTER TYPE … ADD VALUE` is deliberately not used because it cannot run inside Supabase's transactional migrations.) |

## Cloud phase — DEPLOYED 2026-10-08 (project `student_pay`, ref
`gydamrbanegvkgztqovf`, region `ap-northeast-2`, org `pavo-bit's Org`)

Credentials appeared mid-session (`supabase projects list` succeeded where it
previously returned `AccessTokenRequiredError`). Identity confirmed before any
mutation: exactly one `student_pay` project (`ACTIVE_HEALTHY`, Postgres 17,
created 2026-10-06); the sibling `pavo-bit's Project` is `INACTIVE` and was
never touched.

```bash
supabase link --project-ref gydamrbanegvkgztqovf   # {"project_ref":"gydamrbanegvkgztqovf"}
supabase migration list   # BEFORE: all 21 local, all remote "" (fresh DB, zero history)
supabase db push --dry-run  # exact 001→021 plan, no destructive ops
supabase db push            # applied 001→021, "Finished supabase db push."
supabase migration list   # AFTER: all 21 local==remote (MATCHED 21/21, PENDING 0)
```

Remote state was an empty project (no history, no manual objects), so there
was no divergence to resolve — State A in its purest form. No
`db reset --linked`, no dump/restore, no data touched (there was none).

Post-push proof, executed against the live database:

| Check | Result |
| --- | --- |
| 20/20 tables present | `tables_present = 20` |
| RLS enabled 17/17 | `rls_on = 17` |
| 10 seeded categories | `categories = 10` |
| 11/11 RPCs, 9 DEFINER + 2 INVOKER | exact match |
| `verify_021_applied.sql` | `d1_fix_present = t`, `d2_fix_present = t` |
| Edge `payments-webhook` deployed (73 kB) | `Deployed Functions ["payments-webhook"]` |
| Synthetic secret set (`PROVIDER_WEBHOOK_SECRET`, random 64-hex, test-only) | `count = 1` |
| `cloud_webhook_smoke.ps1` vs deployed URL | 12/12 PASS (W8/W1a/W1b/W1c/W4/W3/W3b/W0/W2·W7/W5/W6a/W6b) |
| Privileged read of `provider_events` | w0 sent twice → 1 row; stale/future/malformed/bad-sig → 0 rows; unknown → 1 row `unknown`; out-of-order pair → 1 row each, no demotion |
| Reconciliation P1 live | flagged the synthetic succeeded-without-ledger row (see below) |

`reconcile_provider_ledger` was additionally executed live as the privileged
role and returned the synthetic W6-terminal row as
`provider_success_without_ledger` — the P2-`unknown` path and P1 path both
behave on cloud data (021-D2 proven live, not just by definition check).

Live synthetic rows deliberately retained as evidence (4 rows,
`provider='synthetic_smoke'`); zero test auth users remain (created 2,
deleted 2, verified 0).

## Real-JWT RLS matrix — BLOCKED on a dashboard toggle (narrowed)

`cloud_rls_rpc_test.ps1` (committed) builds two confirmed users and drives
the full matrix through PostgREST. It stopped at sign-in with the exact
server message:

```text
{"code":422,"error_code":"email_provider_disabled","msg":"Email logins are disabled"}
```

`/auth/v1/settings` confirms no password/email provider on the project, and
SMS needs a Twilio provider that does not exist. So: user creation works,
JWT issuance is impossible until a human either enables an auth provider in
the dashboard or configures SMS. Test users were deleted; no residue. What
this leaves unverified is ONLY the dynamic JWT-filtering layer — every other
security control (policies live, RLS on, RPC modes, guard triggers, webhook
dedupe) is proven above against the real project.

## Operator runbook for the cloud phase

Read-only commands first, in this order. Stop at the first `STOP` gate.

```bash
# 0. Prerequisite: free disk space on the volume Docker uses, otherwise
#    `supabase start`/`--linked` local helpers fail. No remote effect.
supabase --version                      # expected: 2.120.0

# 1. Authenticate (browser or token). Never commit the token.
supabase login
#    or:  setx SUPABASE_ACCESS_TOKEN "sbp_..."

# 2. Confirm identity BEFORE anything else. STOP if the ref is not the
#    student_pay project.
supabase projects list
supabase link --project-ref <PROJECT_REF>   # writes .temp/project-ref only

# 3. Read-only remote inspection (Phase 1 / 2).
supabase migration list                    # repo 001-021 vs remote history
supabase db dump --linked --schema public --file E:/dump_schema_only.sql
supabase functions list
```

Reconciliation table to fill in (one row per migration; a number present in
the remote history but absent here is `UNKNOWN` and must be investigated
before any push):

| Migration | Local | Cloud | Status |
| --- | --- | --- | --- |
| 001–017 | ✓ | ? | ? |
| 018_hardening | ✓ | ? | ? |
| 019_audit_reconcile | ✓ | ? | ? |
| 020_provider_webhooks | ✓ | ? | ? |
| 021_validation_fixes | ✓ | ? | ? |

Decision gates:

* `STOP A` — remote schema diverges from remote migration history.
* `STOP B` — the dry run contains `DROP`, `DELETE`, `TRUNCATE`, data
  rewriting, constraint removal or any RLS weakening.
* `STOP C` — a migration exists remotely that this repository does not know.

```bash
# 4. Dry run (prints the exact plan; applies nothing).
supabase db push --dry-run

# 5. Apply ONLY after the gates above pass. Never --include-all.
supabase db push

# 6. Verify 021 landed and both fixes are live.
supabase db push --dry-run                 # expect "no pending migrations"
```

Post-deploy SQL, run in the dashboard SQL editor as `postgres` (never as a
client role), to prove 021 is present and correct. The same statements are
kept as `supabase/tests/local/verify_021_applied.sql` and were executed
against the locally rebuilt database, where they returned
`d1_fix_present = t`, `d2_fix_present = t`, `mark_request_paid` →
`SECURITY DEFINER`, `reconcile_provider_ledger` → `SECURITY INVOKER`:

```sql
-- D1: the RPC must carry the bypass flag for its own audited write.
select pg_get_functiondef('public.mark_request_paid(uuid)'::regprocedure)
  like '%app.bypass_row_guard%' as d1_fix_present;

-- D2: P2 must no longer reference the non-existent 'provider' enum label.
select pg_get_functiondef('public.reconcile_provider_ledger(timestamptz)'::regprocedure)
  not like '%payment_method = ''provider''%' as d2_fix_present;

-- Both must be SECURITY DEFINER / INVOKER as designed.
select proname, prosecdef
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public'
   and proname in ('mark_request_paid','reconcile_provider_ledger');
```

Then RLS/cross-user and RPC verification with **two dedicated test accounts**
(`supabase/tests/rls_checks.sql` and the suites under `supabase/tests/local/`
are the checklists; never use real students' data), and finally:

```bash
supabase secrets set PROVIDER_WEBHOOK_SECRET=<provider secret>
supabase functions deploy payments-webhook
```

`verify_jwt = false` for this function is already declared in
`supabase/config.toml`; the HMAC check is its only authentication.

Synthetic webhook smoke test (payloads are synthetic, NOT provider-originated):

```powershell
$env:PROVIDER_WEBHOOK_SECRET = '<same secret as the function>'
supabase/tests/local/edge/cloud_webhook_smoke.ps1 `
  -Url https://<ref>.supabase.co/functions/v1/payments-webhook
```