import 'package:supabase_flutter/supabase_flutter.dart';
import '../payment/payment_environment.dart';
import 'supabase_config.dart';

/// Single Supabase initialization boundary.
///
/// Call once from `main()` before `runApp`. Safe to call when no
/// credentials are supplied in local/dev/test mode — it simply no-ops so
/// unit/widget tests keep running without network or --dart-define flags.
/// Production and staging builds fail closed when credentials are missing.
abstract final class SupabaseBootstrap {
  static bool _initialized = false;
  static bool get initialized => _initialized;

  static Future<void> initialize() async {
    if (_initialized) return;
    if (!SupabaseConfig.isConfigured) {
      if (AppEnvironment.requiresBackendConfig) {
        throw StateError(
          'SUPABASE_URL and SUPABASE_ANON_KEY must be configured for '
          '${AppEnvironment.current.name} builds.',
        );
      }
      return;
    }
    await Supabase.initialize(
      url: SupabaseConfig.url,
      // ignore: deprecated_member_use
      anonKey: SupabaseConfig.anonKey,
    );
    _initialized = true;
  }

  /// Null when running in mock mode (tests / no --dart-define).
  static SupabaseClient? get client =>
      _initialized ? Supabase.instance.client : null;
}
