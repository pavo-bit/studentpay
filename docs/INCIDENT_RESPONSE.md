# INCIDENT RESPONSE — Studentpe (initial; see RUNBOOK.md)

Severity: P0 = cross-user data access, ledger drift, unauthorized write,
secret exposure, webhook bypass. P0 stops the pilot. No workarounds for P0.

1. Ledger drift → `reconcile_ledger` + `reconcile_provider_ledger`. Never
   hand-edit financial rows; repair only via explicit audited RPC.
2. Cross-user access → rotate keys, freeze deploys, reproduce with two test
   accounts, fix policy/RPC, re-run `rls_checks.sql` before reopening.
3. Webhook 401s → suspect secret rotation/desync. 500s → suspect DB; retries
   are idempotent by `(provider, event_id)` design.
4. Record: what failed, why, what was verified, what was not, human decision
   needed. Never improvise risky workarounds on production data.
