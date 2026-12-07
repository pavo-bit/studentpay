/// Deployment environment separation + production fail-closed guards.
///
/// Source: `--dart-define=APP_ENV=<local|development|staging|production>`.
/// Default is development so plain `flutter run` / tests never touch
/// production behavior. Secrets are NEVER read here — provider secrets
/// live server-side (Edge Functions); the client only ever sees key IDs.
///
/// Fail-closed rule: in production builds, simulated money movement is a
/// programming error, not a fallback. [PaymentService] rejects a
/// simulated gateway when [isProduction] is true, and infra failures
/// surface as typed failures (SERVICE_UNAVAILABLE / PAYMENT_UNKNOWN),
/// never as fake success.
enum AppEnvironment {
  local,
  development,
  staging,
  production;

  /// Compiled-in environment. Override per lane:
  /// `--dart-define=APP_ENV=staging`.
  static AppEnvironment get current {
    const raw = String.fromEnvironment('APP_ENV', defaultValue: 'development');
    return AppEnvironment.values.firstWhere(
      (e) => e.name == raw.toLowerCase(),
      orElse: () => AppEnvironment.development,
    );
  }

  static bool get isProduction => current == AppEnvironment.production;
  static bool get isStaging => current == AppEnvironment.staging;
  static bool get isDevelopment =>
      current == AppEnvironment.development || current == AppEnvironment.local;

  /// Production and staging builds must have explicit backend config and
  /// never silently fall back to demo mode.
  static bool get requiresBackendConfig => isProduction || isStaging;

  /// Simulation is allowed everywhere EXCEPT production.
  static bool get simulationAllowed => !isProduction;

  /// Guards construction-time misuse: throws in production only.
  static void requireRealProviders({
    required bool usingSimulation,
    required String what,
  }) {
    if (isProduction && usingSimulation) {
      throw StateError(
        'Simulated $what is forbidden in production builds. '
        'Bind a real provider adapter (staging sandbox or production).',
      );
    }
  }
}
