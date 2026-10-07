// Central Supabase configuration — single source of truth.
//
// SECURITY: Flutter may contain ONLY the publishable key.
// Never put service_role / secret keys here. Supply values via:
//   flutter run --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
abstract final class SupabaseConfig {
  /// Supabase project URL, e.g. https://xyz.supabase.co
  static const url = String.fromEnvironment('SUPABASE_URL', defaultValue: '');

  /// Publishable (anon) key. Named SUPABASE_ANON_KEY for dart-define;
  /// the dashboard may label it "publishable key".
  static const anonKey =
      String.fromEnvironment('SUPABASE_ANON_KEY', defaultValue: '');

  static bool get isConfigured => url.isNotEmpty && anonKey.isNotEmpty;
}
