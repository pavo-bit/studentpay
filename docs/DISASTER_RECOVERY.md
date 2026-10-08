# DISASTER RECOVERY — Studentpe (UNVERIFIED)

No backup/restore has been demonstrated. Before pilot:

1. Enable Supabase backups/PITR on `student_pay`; record plan limits.
2. Restore to a staging project; verify users, profiles, wallets,
   transactions, goals, splits, debts, settlements, provider_events, audit
   state; re-run both reconcile RPCs — zero silent drift required.
3. Record here: RPO, RTO, backup frequency, restore procedure, owner,
   verification steps, drill date + evidence.

Until step 2 is executed with evidence, backup readiness is UNVERIFIED —
configuration alone is not proof.
