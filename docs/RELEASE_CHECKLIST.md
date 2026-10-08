# RELEASE CHECKLIST — Studentpe controlled pilot

Freeze: `git status` clean; chain fingerprint
`70533a427d3ddf76158846bcba532bb837b6cd60f1ca2205f9d1ef8b9d4f3cd9`
recomputed over `supabase/migrations/` (see VALIDATION_RECORD.md).

- [ ] `flutter analyze` clean (evidence: output, not memory)
- [ ] `flutter test` ≥406 passing, 0 skipped/weakened
- [ ] Agent eval: corpus 745 exact; thresholds green (see AGENT_SAFETY.md)
- [ ] `run_local_validation.ps1` 11/11 PASS from clean rebuild
- [ ] `supabase migration list` reconciled; `db push --dry-run` clean; pushed
- [ ] `verify_021_applied.sql` → d1=t, d2=t on cloud
- [ ] Two-account cloud RLS matrix green (A→A allow, A→B deny, B→B allow, B→A deny)
- [ ] Cloud RPC authz/idempotency matrix green on test data only
- [ ] `payments-webhook` deployed; synthetic smoke green (SYNTHETIC label kept)
- [ ] Provider sandbox end-to-end green (provider-originated, not synthetic)
- [ ] Real OTP matrix green on a physical device; no OTP logged
- [ ] LLM served via server proxy (no prod key in `--dart-define`), safety suite green
- [ ] FCM decision recorded (implemented or explicitly deferred with reason)
- [ ] Backups enabled + staging restore drill green, RPO/RTO recorded
- [ ] This checklist signed by release owner with commit SHA

Status labels only: VERIFIED / PARTIALLY VERIFIED / BLOCKED / UNTESTED / FAILED.
"Production ready" is claimed only when every box above is VERIFIED.
