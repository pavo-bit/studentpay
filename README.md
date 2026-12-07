# Studentpe (StudentPay)

A student-focused financial companion built with Flutter and Supabase — **Pay. Understand. Predict. Improve.**

> **Note:** Payments in the default/demo configuration are simulated for learning and testing; no real money moves unless a production payment provider is bound.

## Features

- **Dashboard & Finance Engine:** Deterministic balance, safe-to-spend, runway, and financial wellness calculations (`lib/core/finance/finance_engine.dart`).
- **Payments & QR Scanner:** Live camera QR capture (`mobile_scanner`), gallery QR decoding (`image_picker`), idempotent payment intents, and server-side recipient resolution (`resolve_recipient` RPC).
- **Activity, Splits & Goals:** Transaction ledger, group expense splits, debt settlements, and savings goal simulations.
- **AI Financial Assistant:** Tool-grounded agent (`lib/features/agent/`) with deterministic fallbacks and strict numeric/safety verification.

## Running Locally

### Demo Mode (no backend required)

```bash
flutter pub get
flutter run
```

Demo login credentials: phone `1234567890`, OTP `1234`.

### Supabase Mode

Pass credentials via `--dart-define` (staging and production builds fail closed if omitted):

```bash
flutter run \
  --dart-define=APP_ENV=staging \
  --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<publishable-anon-key>
```

## Testing

```bash
flutter test
```

Supabase migrations (`001`–`025`) and local SQL security/reconciliation checks live in `supabase/migrations/` and `supabase/tests/`. See [docs/SECURITY.md](docs/SECURITY.md) for security invariants.
