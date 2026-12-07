# SECURITY — Studentpe

## Invariants (all VERIFIED locally; cloud re-verification BLOCKED — no access)

1. Financial writes are RPC-only. Ledger tables (`transactions`, `wallets`,
   `topup_intents`, etc.) expose **no** direct INSERT/UPDATE/DELETE RLS
   policies; wallets are provisioned by the `auth.users` trigger and
   `SECURITY DEFINER` RPCs check `auth.uid()` ownership, limits, and
   non-negative balance inside one transaction (migrations 015, 018, 021–025).
2. RLS is enabled on all 20 user tables. Cross-user row filtering is asserted
   **statically** from `pg_policies` locally (harness limit documented in
   `validate_2_security.sql`); dynamic PostgREST+JWT verification is REQUIRED
   against cloud before pilot (`supabase/tests/rls_checks.sql` + 2 accounts).
3. Completed ledger rows are immutable (trigger rejects UPDATE and DELETE).
   Wallet balances move only inside RPCs; direct balance writes are rejected
   by the guard trigger.
4. Webhook intake authenticates by HMAC-SHA256 over raw bytes + 15-minute
   freshness window; `verify_jwt = false` for `payments-webhook` is
   intentional (provider has no Supabase JWT). Replay/dupes converge by
   `(provider, event_id)` unique constraint; unknown statuses never promote.
5. No service-role / provider / webhook / DB secrets in Flutter or git.
   Client compile-time surface is exactly: `SUPABASE_URL`, `SUPABASE_ANON_KEY`,
   `APP_ENV`, `AGENT_LLM_{ENDPOINT,API_KEY,MODEL,PROVIDER}`.

## Known open risk

- `AGENT_LLM_API_KEY` via `--dart-define` is extractable from the app binary.
  Do NOT put a production LLM key there. Correct path: server-side LLM proxy
  (Edge Function) — not yet built. Until then: LLM = BLOCKED for production.
- Android permissions are minimal and justified: `INTERNET`, `CAMERA`
  (QR, `required=false`), `POST_NOTIFICATIONS`. No location/contacts/SMS.
