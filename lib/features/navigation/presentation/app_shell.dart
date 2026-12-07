import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/auth_scope.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_text_styles.dart';
import '../../../core/data/repository_provider.dart';
import '../../../core/finance/finance_engine.dart';
import '../../../core/sync/connectivity_service.dart';
import '../../../core/sync/finance_cache.dart';
import '../../../core/notifications/notification_hub.dart';
import '../../../core/notifications/notification_provider.dart';
import '../../../core/notifications/notification_store.dart';
import '../../../core/sync/finance_session.dart';
import '../../../core/sync/secure_store.dart';
import '../../../core/widgets/states.dart';
import '../../../data/supabase/supabase_auth_repository.dart';
import '../../profile/data/profile_repository.dart';
import '../../auth/data/session_store.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../home/presentation/pages/home_page.dart';
import '../../payments/presentation/pages/pay_page.dart';
import '../../activity/presentation/pages/activity_page.dart';
import '../../goals/presentation/pages/goals_page.dart';
import '../../agent/presentation/pages/agent_page.dart';
import '../../payments/presentation/payment_scope.dart';
import '../../payments/domain/payment_intent_store.dart';
import '../../payments/domain/payment_service.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  /// Single authoritative finance state for the session. Hydrated by
  /// [FinanceSession] (cache first, server wins) — never hardcoded.
  late final FinanceEngine _engine = FinanceEngine.fromMocks();

  /// One payment service for the whole shell lifetime: shared in-flight
  /// guard, shared idempotency horizon, one audit stream. Backed by the
  /// authoritative backend automatically when Supabase is configured.
  late final PaymentService _payments =
      PaymentService.forEngine(_engine);

  NotificationHub? _hub;
  StreamSubscription<dynamic>? _linkSub;
  FinanceSession? _session;
  FinanceCache? _cache;
  String? _uid;
  bool _bound = false;

  void _go(int i) => setState(() => _index = i);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = AuthScope.of(context);
    final uid = auth.currentUid;
    if (_bound && uid == _uid) return;
    if (_bound && uid != _uid) {
      // Identity changed under a live shell (account switch without a
      // full teardown): drop the old user's session first so no stale
      // User-A state is ever readable as User B.
      _teardownSession();
    }
    _bound = true;
    _uid = uid;
    _startSession(auth, uid);
  }

  Future<void> _startSession(AuthFlowController auth, String? uid) async {
    // Encrypted tier for sensitive sections. If the platform keystore is
    // unavailable the cache stays on SharedPreferences and honestly
    // reports usesEncryption == false — never a silent plaintext claim.
    SecureStore? secure;
    try {
      final probe = FlutterSecureStore();
      await probe.write('sp.secure.probe', '1');
      await probe.delete('sp.secure.probe');
      secure = probe;
    } catch (_) {
      secure = null;
    }
    final cache = await FinanceCache.load(secure: secure);
    if (!mounted) return;
    if (uid == null) {
      // No identity (should not happen behind AuthGate): stay neutral.
      setState(() => _cache = cache);
      return;
    }
    final sessions = auth.sessions;
    final baseline = auth.financialProfile ??
        sessions?.readFinancial(uid);
    final session = FinanceSession(
      uid: uid,
      engine: _engine,
      cache: cache,
      connectivity: const ConnectivityService(),
      prefsRepo: RepositoryProvider.financialPrefs(sessions: sessions),
      txnRepo: RepositoryProvider.transactions(),
      goalRepo: RepositoryProvider.goals(),
      splitRepo: RepositoryProvider.splits(),
      debtRepo: RepositoryProvider.debts(),
      localBaseline: baseline,
      useServer: RepositoryProvider.useSupabase,
      ensureRecords: _ensureRecords(auth, uid),
    );
    session.addListener(_onSession);
    setState(() {
      _cache = cache;
      _session = session;
    });
    await session.boot();
    if (!mounted) return;
    // Crash recovery: resolve intents the previous process left mid-flight
    // (same keys, never fresh payments). Best-effort and silent unless a
    // resolution actually confirms money movement.
    try {
      final journal =
          PaymentIntentJournal((await SharedPreferences.getInstance()));
      _payments.attachJournal(journal, uid);
      // Resolved successes already mirrored into the engine by
      // recoverUnresolved; the next regular sync reconciles the rest.
      await _payments.recoverUnresolved();
    } catch (_) {
      // Recovery is advisory; the session already booted honestly.
    }
    if (!mounted) return;
    await _initNotifications(uid, sessions);
  }

  /// Best-effort notification wiring: real on-device delivery when the OS
  /// permits, silent no-op otherwise. Never blocks boot, never fabricates
  /// a "sent" state — the hub records only actual provider calls.
  Future<void> _initNotifications(
      String uid, SessionStore? sessions) async {
    try {
      final hub = NotificationHub(
        provider: LocalNotificationProvider(),
        store: NotificationStore(
            (await SharedPreferences.getInstance())),
        loadPrefs: (id) =>
            LocalPrefsRepository(sessions).loadNotifications(id),
      );
      final ready = await hub.initialize();
      if (!mounted) {
        hub.dispose();
        return;
      }
      _hub?.dispose();
      _hub = hub;
      _linkSub?.cancel();
      _linkSub = hub.deepLinks.listen((route) {
        if (!mounted) return;
        switch (route) {
          case 'studentpe://pay':
            _go(1);
          case 'studentpe://activity':
            _go(2);
          case 'studentpe://goals':
            _go(3);
          default:
            _go(0);
        }
      });
      if (ready) {
        await hub.requestPermission();
        await _evaluateAlerts(uid);
      }
    } catch (_) {
      // Notifications are advisory; the app works fully without them.
    }
  }

  /// Runs deterministic proactive evaluation against the live engine and
  /// delivers newly-fired alerts through policy + provider + history.
  Future<void> _evaluateAlerts(String uid) async {
    final hub = _hub;
    if (hub == null) return;
    final s = _session;
    final cache = _cache;
    if (s == null ||
        cache == null ||
        s.status != FinanceSessionStatus.ready) {
      return;
    }
    try {
      await hub.evaluateAndNotify(
        uid: uid,
        balance: _engine.balance,
        safeToday: _engine.safeToday,
        spentToday: _engine.spentToday,
        normalDaily: _engine.normalDaily,
        runway: _engine.runway,
        monthSpent: _engine.monthSpent,
        monthlyIncome:
            s.localBaseline?.monthlyIncome ?? _engine.monthSpent,
        fixedCommitments:
            s.localBaseline?.fixedCommitments ?? 0,
        savingsTarget: s.localBaseline?.savingsTarget ?? 0,
        allowanceDay: s.localBaseline?.allowanceDay ?? 1,
        savedThisMonth: _engine.savedThisMonth,
        goals: cache.loadGoals(uid),
        debts: cache.loadDebts(uid),
        now: DateTime.now(),
      );
    } catch (_) {
      // Advisory only.
    }
  }

  /// Best-effort idempotent bootstrap of profile + financial_profile +
  /// wallet rows after onboarding. Failures are swallowed: boot-time reads
  /// decide the outcome and the next sync retries.
  Future<void> Function()? _ensureRecords(
      AuthFlowController auth, String uid) {
    final repo = auth.repo;
    if (!RepositoryProvider.useSupabase) return null;
    if (repo is! SupabaseAuthRepository) return null;
    final sessions = auth.sessions;
    final profile = sessions?.readProfile(uid);
    if (profile == null || profile.fullName.isEmpty) return null;
    return () => repo.ensureAppRecords(
          fullName: profile.fullName,
          college: profile.college,
          course: profile.course,
          academicYear: profile.academicYear,
          livingSituation: profile.livingSituation,
        );
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  void _teardownSession() {
    _session?.removeListener(_onSession);
    _session?.dispose();
    _session = null;
  }

  @override
  void dispose() {
    // Signed-out teardown: drop this user's cached projection AND their
    // payment-intent journal so the next login never sees either. Engine
    // state dies with the shell.
    final cache = _cache;
    final uid = _uid;
    if (cache != null && uid != null) {
      cache.clearUser(uid);
      PaymentIntentJournal(cache.prefs).clearUser(uid);
    }
    _session?.removeListener(_onSession);
    _session?.dispose();
    _linkSub?.cancel();
    _hub?.dispose();
    _hub = null;
    _engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session == null) {
      return const Scaffold(
        body: SafeArea(
          child: Center(
            child: LoadingState(message: 'Loading your money...'),
          ),
        ),
      );
    }
    return FinanceSessionScope(
      session: session,
      child: PaymentScope(
        service: _payments,
        child: FinanceScope(
          engine: _engine,
          child: Scaffold(
          body: IndexedStack(
            index: _index,
            children: [
              _sessionBody(HomePage(onQuickAction: _go)),
              PayPage(onHistory: _go),
              const ActivityPage(),
              const GoalsPage(),
              const AgentPage(),
            ],
          ),
          bottomNavigationBar: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              border: const Border(
                  top: BorderSide(color: AppColors.divider)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.05),
                  blurRadius: 16,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: 8, vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    Expanded(child: _item(0, Icons.home_rounded, 'Home')),
                    Expanded(
                        child: _item(1, Icons.qr_code_scanner_rounded, 'Pay')),
                    Expanded(
                        child: _item(2, Icons.receipt_long_rounded, 'Activity')),
                    Expanded(
                        child: _item(3, Icons.savings_outlined, 'Goals')),
                    Expanded(
                        child: _item(4, Icons.smart_toy_outlined, 'Agent')),
                  ],
                ),
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }

  /// Session-gated body: contradictory numbers never render during init.
  Widget _sessionBody(Widget ready) {
    final session = _session!;
    switch (session.status) {
      case FinanceSessionStatus.bootstrapping:
      case FinanceSessionStatus.loading:
        return const SafeArea(
          child: Center(
            child: LoadingState(
              message: 'Loading your money...',
              subMessage: 'Reading your saved financial state.',
            ),
          ),
        );
      case FinanceSessionStatus.ready:
        return ready;
      case FinanceSessionStatus.empty:
        return SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('No financial data yet',
                      style: AppTextStyles.sectionTitle()),
                  const SizedBox(height: 8),
                  Text(
                    'Complete financial setup so safe-to-spend and runway can be calculated.',
                    textAlign: TextAlign.center,
                    style: AppTextStyles.secondary(),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: () => session.boot(),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        );
      case FinanceSessionStatus.error:
        return SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Couldn’t load your money',
                      style: AppTextStyles.sectionTitle()),
                  const SizedBox(height: 8),
                  Text(
                    session.errorMessage ??
                        'Something went wrong. Try again.',
                    textAlign: TextAlign.center,
                    style: AppTextStyles.secondary(),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: () => session.boot(),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        );
      case FinanceSessionStatus.offline:
        return SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.wifi_off_rounded,
                      size: 40, color: AppColors.warning),
                  const SizedBox(height: 12),
                  Text('You’re offline',
                      style: AppTextStyles.sectionTitle()),
                  const SizedBox(height: 8),
                  Text(
                    session.errorMessage ??
                        'Reconnect to load your financial state.',
                    textAlign: TextAlign.center,
                    style: AppTextStyles.secondary(),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: () => session.boot(),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        );
    }
  }

  Widget _item(int i, IconData icon, String label) {
    final selected = _index == i;
    return GestureDetector(
      onTap: () => _go(i),
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primarySoft
              : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                color: selected
                    ? AppColors.primary
                    : AppColors.caption,
                size: 24,
                semanticLabel: label),
            const SizedBox(height: 2),
            Text(label,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: selected
                        ? AppColors.primary
                        : AppColors.caption)),
          ],
        ),
      ),
    );
  }
}
