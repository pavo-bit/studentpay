# AUTH — Studentpe

- Supabase Auth is the session authority (`SessionStore`, `AuthScope`,
  `AuthGate`). Demo OTP `+911234567890` / `1234` exists ONLY in
  `DemoAuthRepository` (dev); production path binds the real project URL +
  publishable key via `--dart-define`.
- Local `config.toml`: email signup on, SMS signup off, no production SMTP —
  local/dev values only. Enabling real SMS = dashboard + secrets work, all
  BLOCKED (no access, no SMS provider credentials).

## Real-OTP acceptance (UNTESTED — BLOCKED)

OTP send → verify → invalid → expired → session create/restore/refresh →
logout → account switch → reinstall/relogin → unauthorized denied, on a real
device against the real project. Never log OTP codes. Until then:
`LIVE OTP = BLOCKED`.
