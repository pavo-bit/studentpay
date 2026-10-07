import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/finance/finance_engine.dart';
import '../../features/profile/data/profile_repository.dart';
import '../../features/shared/models.dart';
import '../../features/shared/repositories.dart';
import 'agent_context.dart';
import 'connectivity_service.dart';
import 'finance_cache.dart';

/// App initialization / sync states. The UI renders a distinct state for
/// each — never contradictory numbers during startup.
enum FinanceSessionStatus {
  bootstrapping,
  loading,
  ready,
  empty,
  error,
  offline,
}

/// Orchestrates persistent financial state → local projection → engine.
///
/// Flow:
/// ```text
/// Authentication
///  ↓
/// load financial state (cache first, then server)
///  ↓
/// hydrate local projection
///  ↓
/// initialize FinanceEngine
///  ↓
/// render Home
/// ```
///
/// Conflict policy: server wins. Local cache is overwritten from the
/// server on every successful sync; financial values are never merged by
/// summation. Idempotent RPCs make replay safe.
///
/// Demo mode (no Supabase): SessionStore baseline + [FinanceCache] are the
/// authority. Restart restores the exact cached engine snapshot.
class FinanceSession extends ChangeNotifier {
  final String uid;
  final FinanceEngine engine;
  final FinanceCache cache;
  final ConnectivityService connectivity;
  final FinancialProfile? localBaseline;

  /// Repositories; mocks in demo, Supabase in production. Resolved by the
  /// caller (AppShell factory) so tests inject fakes. Wallet balance rides
  /// on [TransactionRepository.fetchWalletBalance] (owner-scoped `wallets`
  /// row, never written client-side).
  final FinancialPrefsRepository prefsRepo;
  final TransactionRepository txnRepo;
  final GoalRepository goalRepo;
  final SplitRepository splitRepo;
  final DebtRepository debtRepo;

  /// True when a Supabase backend is reachable for authoritative reads.
  final bool useServer;

  /// Best-effort idempotent record bootstrap (Supabase
  /// `ensureAppRecords`). Null in demo.
  final Future<void> Function()? ensureRecords;

  FinanceSessionStatus status = FinanceSessionStatus.bootstrapping;

  /// True when showing cached data newer than the last confirmed sync,
  /// or when the last server refresh failed.
  bool stale = false;
  String? errorMessage;
  DateTime? lastSyncAt;
  String? serverRevision;

  StreamSubscription<bool>? _connectivitySub;
  bool _disposed = false;
  bool _syncing = false;

  FinanceSession({
    required this.uid,
    required this.engine,
    required this.cache,
    required this.connectivity,
    required this.prefsRepo,
    required this.txnRepo,
    required this.goalRepo,
    required this.splitRepo,
    required this.debtRepo,
    this.localBaseline,
    this.useServer = false,
    this.ensureRecords,
  });

  void _set(FinanceSessionStatus s, {String? error}) {
    if (_disposed) return;
    status = s;
    errorMessage = error;
    notifyListeners();
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  /// Cache-first boot: instant honest UI, then authoritative refresh.
  Future<void> boot() async {
    _set(FinanceSessionStatus.loading);
    final cachedWallet = cache.usesSecureTier
        ? await cache.loadWalletSnapshotSecure(uid)
        : cache.loadWalletSnapshot(uid);
    final cachedTxns = cache.usesSecureTier
        ? await cache.loadTransactionsSecure(uid)
        : cache.loadTransactions(uid);
    if (cachedWallet != null) {
      engine.hydrate(
        balance: cachedWallet.balance,
        safeToday: cachedWallet.safeToday,
        spentToday: cachedWallet.spentToday,
        normalDaily: cachedWallet.normalDaily,
        monthSpent: cachedWallet.monthSpent,
        monthReceived: cachedWallet.monthReceived,
        savedThisMonth: cachedWallet.savedThisMonth,
        runway: cachedWallet.runway,
        nextAllowance: cachedWallet.nextAllowance,
        budgetScore: cachedWallet.budgetScore,
        savingsScore: cachedWallet.savingsScore,
        stabilityScore: cachedWallet.stabilityScore,
        bufferScore: cachedWallet.bufferScore,
        freshTxns: cachedTxns,
      );
      stale = true;
      _set(FinanceSessionStatus.ready);
    } else if (localBaseline != null) {
      // First launch after onboarding: seed the engine from the baseline
      // inputs. Balance comes from the baseline; safe/runway derive below.
      engine.hydrate(
        balance: localBaseline!.currentBalance,
        safeToday: 0,
        spentToday: 0,
        normalDaily: 340,
        monthSpent: 0,
        monthReceived: localBaseline!.monthlyIncome,
        savedThisMonth: 0,
        runway: DateTime.now().add(const Duration(days: 12)),
        nextAllowance: DateTime.now().add(const Duration(days: 12)),
        budgetScore: 82,
        savingsScore: 71,
        stabilityScore: 73,
        bufferScore: 76,
        freshTxns: const [],
      );
      engine.applyFinancialProfile(localBaseline!);
      stale = true;
      _set(FinanceSessionStatus.ready);
    }

    final online = await connectivity.isOnline();
    if (_disposed) return;
    if (!online) {
      if (status == FinanceSessionStatus.ready) {
        stale = true;
        _notify();
        _watchConnectivity();
        return;
      }
      _set(FinanceSessionStatus.offline,
          error: 'You appear to be offline. Showing saved data when '
              'available — reconnect to refresh.');
      _watchConnectivity();
      return;
    }

    if (!useServer) {
      // Demo authority is baseline + cache; nothing to reconcile against.
      if (status != FinanceSessionStatus.ready) {
        _set(FinanceSessionStatus.empty,
            error: 'No financial data yet. Complete setup to begin.');
      } else {
        stale = cache.isStale(uid);
        await cache.saveMeta(uid);
        _notify();
      }
      _watchConnectivity();
      return;
    }

    await refreshFromServer();
    _watchConnectivity();
  }

  /// Pulls authoritative server state, reconciles (server wins),
  /// recalculates the engine and refreshes the cache.
  ///
  /// Offline → returns false with [errorMessage] set; cached numbers stay
  /// on screen untouched. Never fabricates success.
  Future<bool> refreshFromServer() async {
    if (_syncing) return false;
    if (!await connectivity.isOnline()) {
      if (_disposed) return false;
      errorMessage = 'You appear to be offline. Cached data is unchanged.';
      stale = true;
      notifyListeners();
      return false;
    }
    if (_disposed) return false;
    _syncing = true;
    try {
      final ensure = ensureRecords;
      if (ensure != null) {
        try {
          await ensure();
        } catch (_) {
          // Bootstrap is best-effort; reads below decide the outcome.
        }
      }

      // Financial inputs: server row wins when present; otherwise push the
      // local onboarding baseline up once (offline-onboarding recovery).
      var prefs = await prefsRepo.load(uid);
      if (prefs == null && localBaseline != null) {
        try {
          await prefsRepo.save(uid, localBaseline!);
          prefs = localBaseline;
        } catch (_) {
          prefs = localBaseline;
        }
      }

      double balance;
      try {
        balance =
            await txnRepo.fetchWalletBalance() ?? engine.balance;
      } catch (_) {
        balance = prefs?.currentBalance ?? engine.balance;
      }

      final timeline = await txnRepo.fetchTimeline(limit: 200);
      final goals = await goalRepo.fetchAll();
      final splits = await splitRepo.fetchAll();
      final debts = await debtRepo.fetchAll();
      double monthSpent = 0;
      try {
        monthSpent = await txnRepo.fetchMonthSpent();
      } catch (_) {
        monthSpent = 0;
      }

      _hydrateFromServer(
        balance: balance,
        prefs: prefs,
        timeline: timeline,
        monthSpent: monthSpent,
        goals: goals,
        splits: splits,
        debts: debts,
      );

      final revision = 'txns=${timeline.length}|goals=${goals.length}'
          '|splits=${splits.length}|debts=${debts.length}|bal=$balance';
      lastSyncAt = DateTime.now();
      serverRevision = revision;
      stale = false;
      errorMessage = null;
      if (_disposed) return true;
      if (status != FinanceSessionStatus.ready) {
        _set(FinanceSessionStatus.ready);
      } else {
        notifyListeners();
      }

      await _persistCache(
        prefs: prefs,
        timeline: timeline,
        goals: goals,
        splits: splits,
        debts: debts,
        serverRevision: revision,
      );
      return true;
    } catch (e) {
      if (_disposed) return false;
      if (engineHasData) {
        stale = true;
        await cache.markStale(uid);
        errorMessage =
            'Couldn’t refresh from the server. Showing saved values.';
        notifyListeners();
        return false;
      }
      _set(FinanceSessionStatus.error,
          error: 'Couldn’t load your financial data. Try again.');
      return false;
    } finally {
      _syncing = false;
    }
  }

  /// Alias honoring the reconnect flow: network restored → sync.
  Future<bool> sync() => refreshFromServer();

  /// True once numbers have actually been shown. Distinct from a
  /// non-negative default balance so a failed first load reaches the
  /// error state instead of spinning forever.
  bool get engineHasData => status == FinanceSessionStatus.ready;

  void _hydrateFromServer({
    required double balance,
    required FinancialProfile? prefs,
    required List<ActivityTxn> timeline,
    required double monthSpent,
    required List<Goal> goals,
    required List<SplitExpense> splits,
    required List<DebtEntry> debts,
  }) {
    var spentToday = 0.0;
    var received = 0.0;
    final days = <String>{};
    for (final t in timeline) {
      days.add(t.dayGroup);
      if (t.isCredit) {
        received += t.amount.abs();
      } else {
        if (t.dayGroup == 'Today') spentToday += t.amount.abs();
      }
    }
    final debits = monthSpent > 0
        ? monthSpent
        : timeline
            .where((t) => !t.isCredit)
            .fold<double>(0, (s, t) => s + t.amount.abs());
    final normalDaily =
        days.isEmpty ? engine.normalDaily : (debits / days.length);

    // Server wins for ledger-derived fields. Session-local pace inputs
    // (savedThisMonth, scores) are preserved: no server store exists for
    // them, and inventing them from aggregates would corrupt projections.
    final preservedSaved = engine.savedThisMonth;
    final preservedScores = (
      engine.budgetScore,
      engine.savingsScore,
      engine.stabilityScore,
      engine.bufferScore,
    );
    engine.hydrate(
      balance: balance,
      safeToday: engine.safeToday,
      spentToday: spentToday,
      normalDaily: normalDaily <= 0 ? engine.normalDaily : normalDaily,
      monthSpent: debits,
      monthReceived: received,
      savedThisMonth: preservedSaved,
      runway: engine.runway,
      nextAllowance: engine.nextAllowance,
      budgetScore: preservedScores.$1,
      savingsScore: preservedScores.$2,
      stabilityScore: preservedScores.$3,
      bufferScore: preservedScores.$4,
      freshTxns: engine.freshTxns,
    );
    final effectivePrefs = prefs ?? localBaseline;
    if (effectivePrefs != null) {
      // Balance untouched by design: applyFinancialProfile ignores
      // currentBalance and only recomputes safe/runway.
      engine.applyFinancialProfile(effectivePrefs);
    }
  }

  Future<void> _persistCache({
    required FinancialProfile? prefs,
    required List<ActivityTxn> timeline,
    required List<Goal> goals,
    required List<SplitExpense> splits,
    required List<DebtEntry> debts,
    required String serverRevision,
  }) async {
    final effectivePrefs = prefs ?? localBaseline;
    if (effectivePrefs != null) {
      if (cache.usesSecureTier) {
        await cache.saveFinancialProfileSecure(uid, effectivePrefs);
      } else {
        await cache.saveFinancialProfile(uid, effectivePrefs);
      }
    }
    if (cache.usesSecureTier) {
      await cache.saveWalletSnapshotSecure(uid, engine.walletSnapshot());
    } else {
      await cache.saveWalletSnapshot(uid, engine.walletSnapshot());
    }
    // Session writes ride along so restart keeps Pay → Activity continuity.
    final merged = <ActivityTxn>[
      ...engine.freshTxns,
      ...timeline,
    ];
    if (cache.usesSecureTier) {
      await cache.saveTransactionsSecure(uid, merged);
    } else {
      await cache.saveTransactions(uid, merged);
    }
    await cache.saveGoals(uid, goals);
    await cache.saveSplits(uid, splits);
    await cache.saveDebts(uid, debts);
    final ctx = AgentContextBuilder.build(
      timeline: timeline,
      goals: goals,
      splits: splits,
      debts: debts,
      safeToday: engine.safeToday,
    );
    await cache.saveAgentMonthly(uid, ctx.toCacheJson());
    await cache.saveMeta(uid, serverRevision: serverRevision);
  }

  /// Persists session-local engine movement (demo payments, contributions)
  /// so restart restores the exact state. Called by owners after engine
  /// mutations in demo mode; server mode refreshes from RPC confirmations.
  Future<void> persistLocal() async {
    if (cache.usesSecureTier) {
      await cache.saveWalletSnapshotSecure(uid, engine.walletSnapshot());
      await cache.saveTransactionsSecure(uid, engine.freshTxns);
    } else {
      await cache.saveWalletSnapshot(uid, engine.walletSnapshot());
      await cache.saveTransactions(uid, engine.freshTxns);
    }
    await cache.saveMeta(uid, serverRevision: serverRevision);
  }

  /// Logout: clears this user's cached projection and resets the engine
  /// to neutral defaults. Never touches another user's keys.
  Future<void> clearUser() async {
    await cache.clearUser(uid);
    engine.replaceWith(FinanceEngine.fromMocks());
    stale = false;
    lastSyncAt = null;
    serverRevision = null;
    _set(FinanceSessionStatus.bootstrapping);
  }

  void _watchConnectivity() {
    _connectivitySub ??= connectivity.watch().listen((online) async {
      if (_disposed) return;
      if (online) {
        await sync();
      } else if (status == FinanceSessionStatus.ready) {
        stale = true;
        _notify();
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _connectivitySub?.cancel();
    super.dispose();
  }
}

/// Inherited access to the session owner (AppShell). Surfaces use it for
/// stale/offline ribbons and manual refresh — numbers still come from
/// [FinanceEngine] via [FinanceScope].
class FinanceSessionScope extends InheritedNotifier<FinanceSession> {
  const FinanceSessionScope({
    super.key,
    required FinanceSession session,
    required super.child,
  }) : super(notifier: session);

  static FinanceSession? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<FinanceSessionScope>()
      ?.notifier;
}
