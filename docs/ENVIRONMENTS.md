# ENVIRONMENTS — Studentpe

| Environment | Supabase target | APP_ENV | Status |
| --- | --- | --- | --- |
| local/dev | none (demo repos / throwaway PG cluster) | `local` / `development` (default) | VERIFIED |
| staging | `student_pay` staging project (TBD) | `staging` | UNBUILT — no staging project exists yet |
| production | existing `student_pay` project (`main`) | `production` | BLOCKED — no credentials; nothing deployed |

Rules (enforced in code, `lib/core/payment/payment_environment.dart`):

- Secrets come only from `--dart-define` (client publishable values) or Edge
  Function secrets (server values). Never committed, never in the APK beyond
  the 7 publishable compile-time values.
- `simulationAllowed` is false in production: `PaymentService` throws if a
  `SimulatedPaymentGateway` is bound under `APP_ENV=production`. Infra
  failures surface as `SERVICE_UNAVAILABLE` / `PAYMENT_UNKNOWN`, never fake
  success.
- Local validation never touches cloud: `supabase/tests/local/run_local_validation.ps1`
  rebuilds a throwaway PostgreSQL cluster at `E:\pgdata`.
