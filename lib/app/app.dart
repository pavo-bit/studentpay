import 'dart:async';

import 'package:flutter/material.dart';
import 'auth_scope.dart';
import 'theme/app_theme.dart';
import 'theme/studentpe_logo.dart';
import '../core/constants/app_constants.dart';
import '../core/data/repository_provider.dart';
import '../core/services/supabase_bootstrap.dart';
import '../core/widgets/states.dart';
import '../features/auth/data/session_store.dart';
import '../features/auth/presentation/auth_controller.dart';
import '../features/auth/presentation/pages/baseline_page.dart';
import '../features/auth/presentation/pages/financial_setup_page.dart';
import '../features/auth/presentation/pages/profile_page.dart';
import '../features/auth/presentation/pages/welcome_page.dart';
import '../features/navigation/presentation/app_shell.dart';
import '../features/shared/models.dart';

/// App-wide auth state holder. See [AuthScope] in auth_scope.dart.
class StudentPayApp extends StatefulWidget {
  const StudentPayApp({super.key});

  @override
  State<StudentPayApp> createState() => _StudentPayAppState();
}

class _StudentPayAppState extends State<StudentPayApp> {
  late final AuthFlowController _auth;
  StreamSubscription<bool>? _authSub;

  @override
  void initState() {
    super.initState();
    // Synchronous controller so the first frame is deterministic (tests).
    _auth = AuthFlowController(repo: RepositoryProvider.auth());
    _auth.bootstrap();
    _attachStore();
    _subscribeAuthState();
  }

  /// Supabase-mode session tracking: external sign-out, token expiry and
  /// account change all funnel into [AuthFlowController.handleExternalSignOut]
  /// (which never re-triggers sign-out, so no event loop). Re-auth runs a
  /// fresh bootstrap. Demo mode skips this entirely — the mock stream is a
  /// single `false` emission that must not sign anyone out at startup.
  void _subscribeAuthState() {
    if (!SupabaseBootstrap.initialized) return;
    var first = true;
    _authSub = _auth.repo.authStateChanges().listen((signedIn) async {
      if (first) {
        first = false;
        return;
      }
      if (!mounted) return;
      if (signedIn) {
        await _auth.bootstrap();
      } else {
        _auth.handleExternalSignOut();
      }
    });
  }

  /// Loads persisted demo-session flags in the background and re-resolves
  /// the destination. Failures (e.g. unit tests) keep the app in memory-only
  /// mode instead of crashing startup.
  Future<void> _attachStore() async {
    try {
      final store = await SessionStore.load();
      if (!mounted) return;
      _auth.sessions = store;
      await _auth.bootstrap();
    } catch (_) {
      // Memory-only mode.
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _auth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AuthScope(
      controller: _auth,
      child: MaterialApp(
        title: AppBrand.name,
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: const AuthGate(),
      ),
    );
  }
}

/// Central route guard: the auth state — not manual Navigator pushes —
/// decides which destination is visible. Unauthenticated users can never
/// reach Home/Pay/Activity/Goals; authenticated users skip Welcome.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = AuthScope.of(context);
    return ListenableBuilder(
      listenable: auth,
      builder: (context, _) {
        if (auth.bootstrapping) {
          return const Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StudentpeLogoCompact(markSize: 72),
                  SizedBox(height: 24),
                  LoadingState(message: 'Getting things ready...'),
                ],
              ),
            ),
          );
        }
        switch (auth.status) {
          case AuthStatus.ready:
            return const AppShell();
          case AuthStatus.authenticated:
            // Returning student with profile: resume at financial setup only
            // when financial data is actually missing.
            if (auth.hasLocalFinancial) return const AppShell();
            return FinancialSetupPage(controller: auth);
          case AuthStatus.profileIncomplete:
          case AuthStatus.creatingProfile:
            return ProfilePage(controller: auth);
          case AuthStatus.settingFinancialBaseline:
            return BaselinePage(controller: auth);
          case AuthStatus.unauthenticated:
          case AuthStatus.sendingOtp:
          case AuthStatus.otpSent:
          case AuthStatus.verifyingOtp:
          case AuthStatus.error:
            return const WelcomePage();
        }
      },
    );
  }
}
