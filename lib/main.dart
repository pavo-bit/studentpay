import 'package:flutter/material.dart';
import 'app/app.dart';
import 'core/services/supabase_bootstrap.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Reads --dart-define SUPABASE_URL / SUPABASE_ANON_KEY.
  // No-ops in mock mode (tests, offline dev) so existing tests keep passing.
  // Run with Supabase:
  //   flutter run --dart-define=SUPABASE_URL=https://xyz.supabase.co \
  //               --dart-define=SUPABASE_ANON_KEY=<publishable-key>
  await SupabaseBootstrap.initialize();
  runApp(const StudentPayApp());
}
