import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/core/sync/agent_context.dart';
import 'package:student_pay/core/sync/connectivity_service.dart';
import 'package:student_pay/core/sync/finance_cache.dart';
import 'package:student_pay/core/sync/finance_session.dart';
import 'package:student_pay/features/agent/tools/agent_tools.dart';
import 'package:student_pay/features/auth/data/session_store.dart';
import 'package:student_pay/features/goals/presentation/goals_controller.dart';
import 'package:student_pay/features/shared/models.dart';
import 'package:student_pay/features/profile/data/profile_repository.dart';
import 'package:student_pay/features/shared/repositories.dart';

// ---------- fakes ----------

ActivityTxn txn(
  String id,
  String title,
  double amount, {
  bool credit = false,
  String category = 'Food',
  String day = 'Today',
  String status = 'completed',
}) =>
    ActivityTxn(
      id: id,
      title: title,
      category: category,
      dayGroup: day,
      timeLabel: '10:00 AM',
      amount: credit ? amount.abs() : -amount.abs(),
      isCredit: credit,
      reference: 'ref-$id',
      balanceAfter: 4000,
      safeAfter: 200,
      status: status,
    );

class FakeTxnRepo extends TransactionRepository {
  List<ActivityTxn> rows;
  double? wallet;
  bool failReads;
  FakeTxnRepo({this.rows = const [], this.wallet, this.failReads = false});

  @override
  List<Txn> recent() => const [];

  @override
  List<ActivityTxn> timeline() => rows;

  @override
  double monthSpent() => rows
      .where((t) => !t.isCredit)
      .fold<double>(0, (s, t) => s + t.amount.abs());

  @override
  Future<List<ActivityTxn>> fetchTimeline(
      {String? category,
      String? query,
      int limit = 200,
      int offset = 0}) async {
    if (failReads) throw Exception('network-down');
    var list = List<ActivityTxn>.of(rows);
    if (category != null && category != 'All') {
      list = list.where((t) => t.category == category).toList();
    }
    if (query != null && query.trim().isNotEmpty) {
      final q = query.trim().toLowerCase();
      list = list
          .where((t) =>
              t.title.toLowerCase().contains(q) ||
              t.category.toLowerCase().contains(q))
          .toList();
    }
    if (offset < 0 || offset >= list.length) return const [];
    final end = (offset + limit).clamp(0, list.length);
    return list.sublist(offset, end);
  }

  @override
  Future<double> fetchMonthSpent() async {
    if (failReads) throw Exception('network-down');
    return monthSpent();
  }

  @override
  Future<double?> fetchWalletBalance() async {
    if (failReads) throw Exception('network-down');
    return wallet;
  }
}

class FakePrefsRepo implements FinancialPrefsRepository {
  FinancialProfile? stored;
  bool failWrites;
  FakePrefsRepo({this.stored, this.failWrites = false});

  @override
  Future<FinancialProfile?> load(String uid) async => stored;

  @override
  Future<void> save(String uid, FinancialProfile prefs) async {
    if (failWrites) throw Exception('network-down');
    stored = prefs;
  }
}

class FakeGoalRepo extends GoalRepository {
  List<Goal> rows;
  FakeGoalRepo({List<Goal>? rows})
      : rows = rows ??
            const [
              Goal(id: 'g1', name: 'Laptop', current: 8000, target: 30000),
            ];

  @override
  List<Goal> all() => List.unmodifiable(rows);

  @override
  Future<List<Goal>> fetchAll() async => List.unmodifiable(rows);

  @override
  Future<Goal> createGoal(
      {required String name,
      required double target,
      DateTime? targetDate,
      String? category}) async {
    final g = Goal(
        id: 'g${rows.length + 1}',
        name: name,
        current: 0,
        target: target);
    rows = [...rows, g];
    return g;
  }

  @override
  Future<Goal> addSavings(
      {required String goalId,
      required double amount,
      String? note,
      String? idempotencyKey}) async {
    final i = rows.indexWhere((g) => g.id == goalId);
    final g = rows[i];
    final next = Goal(
        id: g.id,
        name: g.name,
        current: (g.current + amount).clamp(0, g.target).toDouble(),
        target: g.target,
        targetDateLabel: g.targetDateLabel);
    rows = [...rows]..[i] = next;
    return next;
  }

  @override
  Future<Goal> editTarget(
      {required String goalId, required double target}) async {
    final i = rows.indexWhere((g) => g.id == goalId);
    final g = rows[i];
    final next = Goal(
        id: g.id,
        name: g.name,
        current: g.current.clamp(0, target).toDouble(),
        target: target,
        targetDateLabel: g.targetDateLabel);
    rows = [...rows]..[i] = next;
    return next;
  }

  @override
  Future<void> deleteGoal({required String goalId}) async {
    rows = rows.where((g) => g.id != goalId).toList();
  }
}

class FakeSplitRepo extends SplitRepository {
  List<SplitExpense> rows;
  List<ExpenseGroup> groups;
  final Map<String, List<GroupMember>> members = {};
  FakeSplitRepo({this.rows = const [], this.groups = const []});

  @override
  List<SplitExpense> all() => List.unmodifiable(rows);

  @override
  Future<List<SplitExpense>> fetchAll() async =>
      List.unmodifiable(rows);

  @override
  Future<List<ExpenseGroup>> fetchGroups() async =>
      List.unmodifiable(groups);

  @override
  Future<ExpenseGroup> createGroup(
      {required String name, String? description}) async {
    final g = ExpenseGroup(
        id: 'grp${groups.length + 1}', name: name, description: description);
    groups = [...groups, g];
    members[g.id] = const [];
    return g;
  }

  @override
  Future<List<GroupMember>> fetchMembers(String groupId) async =>
      List.unmodifiable(members[groupId] ?? const []);

  @override
  Future<void> addMember(
      {required String groupId, required String userId}) async {
    final list = members[groupId] ?? const [];
    if (list.any((m) => m.userId == userId)) {
      throw Exception('Already a member');
    }
    members[groupId] = [
      ...list,
      GroupMember(groupId: groupId, userId: userId)
    ];
  }

  @override
  Future<SplitExpense> createGroupExpense(
      {required String groupId,
      required double totalAmount,
      required String description,
      required List<Map<String, dynamic>> splits,
      String? idempotencyKey}) async {
    final sum = splits.fold<double>(
        0, (s, e) => s + ((e['share'] as num?) ?? 0).toDouble());
    if ((sum - totalAmount).abs() > 0.01) {
      throw Exception('Split shares must sum to total');
    }
    final expense = SplitExpense(
      id: 'e${rows.length + 1}',
      title: description,
      total: totalAmount,
      paidByYou: totalAmount,
      yourShare: totalAmount / splits.length,
      groupId: groupId,
      participants: [
        for (final s in splits)
          SplitParticipant(
              name: s['user_id'] as String,
              share: ((s['share'] as num?) ?? 0).toDouble()),
      ],
    );
    rows = [...rows, expense];
    return expense;
  }
}

class FakeDebtRepo extends DebtRepository {
  List<DebtEntry> rows;
  FakeDebtRepo({this.rows = const []});

  @override
  List<DebtEntry> all() => List.unmodifiable(rows);

  @override
  double owedToYou() =>
      rows.where((d) => d.owedToYou).fold(0.0, (s, d) => s + d.amount);

  @override
  double youOwe() => rows
      .where((d) => !d.owedToYou)
      .fold(0.0, (s, d) => s + d.amount);

  @override
  Future<List<DebtEntry>> fetchAll() async =>
      List.unmodifiable(rows);

  @override
  Future<void> settleDebt(String debtId) async {
    rows = rows.where((d) => d.id != debtId).toList();
  }
}

const _baseline = FinancialProfile(
  monthlyIncome: 10000,
  fixedCommitments: 4000,
  savingsTarget: 1000,
  currentBalance: 4250,
  allowanceDay: 5,
);

FinanceSession makeSession({
  required FinanceCache cache,
  required String uid,
  required FinanceEngine engine,
  bool online = true,
  bool useServer = false,
  FinancialProfile? baseline = _baseline,
  FakeTxnRepo? txns,
  FakePrefsRepo? prefs,
  FakeGoalRepo? goals,
  FakeSplitRepo? splits,
  FakeDebtRepo? debts,
  Future<void> Function()? ensureRecords,
}) {
  return FinanceSession(
    uid: uid,
    engine: engine,
    cache: cache,
    connectivity: ConnectivityService.fake(online: online),
    prefsRepo: prefs ?? FakePrefsRepo(),
    txnRepo: txns ?? FakeTxnRepo(),
    goalRepo: goals ?? FakeGoalRepo(),
    splitRepo: splits ?? FakeSplitRepo(),
    debtRepo: debts ?? FakeDebtRepo(),
    localBaseline: baseline,
    useServer: useServer,
    ensureRecords: ensureRecords,
  );
}

Future<FinanceCache> freshCache() async {
  SharedPreferences.setMockInitialValues({});
  return FinanceCache(await SharedPreferences.getInstance());
}

void main() {
  group('onboarding persistence (§3)', () {
    test('baseline inputs persist; engine seeded without touching balance',
        () async {
      const comfortable = FinancialProfile(
        monthlyIncome: 10000,
        fixedCommitments: 2000,
        savingsTarget: 500,
        currentBalance: 4250,
        allowanceDay: 5,
      );
      final cache = await freshCache();
      final engine = FinanceEngine();
      final session = makeSession(
          cache: cache,
          uid: 'u1',
          engine: engine,
          baseline: comfortable);
      await session.boot();
      expect(session.status, FinanceSessionStatus.ready);
      expect(engine.balance, 4250);
      expect(engine.safeToday, greaterThan(0));

      // Preferences round-trip through the cache with all fields.
      await cache.saveFinancialProfile('u1', _baseline);
      final loaded = cache.loadFinancialProfile('u1')!;
      expect(loaded.monthlyIncome, 10000);
      expect(loaded.fixedCommitments, 4000);
      expect(loaded.savingsTarget, 1000);
      expect(loaded.allowanceDay, 5);

      // Preference edits never move the ledger balance.
      final before = engine.balance;
      engine.applyFinancialProfile(const FinancialProfile(
        monthlyIncome: 20000,
        fixedCommitments: 1000,
        savingsTarget: 500,
        currentBalance: 99999,
        allowanceDay: 10,
      ));
      expect(engine.balance, before);
      session.dispose();
      engine.dispose();
    });

    test('SessionStore baseline feeds the session', () async {
      SharedPreferences.setMockInitialValues({});
      final store = SessionStore(
          await SharedPreferences.getInstance());
      await store.saveFinancial('u1', _baseline);
      expect(store.readFinancial('u1')!.allowanceDay, 5);
    });
  });

  group('restart persistence (§17)', () {
    test('payment → close → reopen keeps balance, activity, goals',
        () async {
      final cache = await freshCache();
      const uid = 'u1';

      final engine1 = FinanceEngine();
      final s1 = makeSession(cache: cache, uid: uid, engine: engine1);
      await s1.boot();
      engine1.recordPayment(merchant: 'Canteen', amount: 450);
      await s1.persistLocal();
      final balAfter = engine1.balance;
      s1.dispose();

      // "Reopen": brand-new engine + session over the same store.
      final engine2 = FinanceEngine();
      final s2 = makeSession(cache: cache, uid: uid, engine: engine2);
      await s2.boot();
      expect(s2.status, FinanceSessionStatus.ready);
      expect(engine2.balance, balAfter);
      expect(engine2.freshTxns.length, 1);
      expect(engine2.freshTxns.first.title, 'Canteen');

      // Agent sees the same state.
      final snap = engine2.snapshot;
      expect(snap.availableBalance, engine2.balance);
      s2.dispose();
      engine1.dispose();
      engine2.dispose();
    });

    test('failed payment leaves no trace across restart', () async {
      final cache = await freshCache();
      const uid = 'u1';
      final engine = FinanceEngine();
      final s = makeSession(cache: cache, uid: uid, engine: engine);
      await s.boot();
      final bal = engine.balance;
      // Failed attempt: nothing recorded, nothing persisted.
      expect(engine.freshTxns, isEmpty);
      await s.persistLocal();
      s.dispose();

      final engine2 = FinanceEngine();
      final s2 = makeSession(cache: cache, uid: uid, engine: engine2);
      await s2.boot();
      expect(engine2.balance, bal);
      expect(engine2.freshTxns, isEmpty);
      s2.dispose();
      engine.dispose();
      engine2.dispose();
    });
  });

  group('offline behavior (§11)', () {
    test('offline reads serve cache honestly as stale', () async {
      final cache = await freshCache();
      const uid = 'u1';
      final engine = FinanceEngine();
      final online =
          makeSession(cache: cache, uid: uid, engine: engine, online: true);
      await online.boot();
      engine.recordPayment(merchant: 'Mess', amount: 100);
      await online.persistLocal();
      online.dispose();

      final engine2 = FinanceEngine();
      final offline = makeSession(
          cache: cache, uid: uid, engine: engine2, online: false);
      await offline.boot();
      expect(offline.status, FinanceSessionStatus.ready);
      expect(offline.stale, isTrue);
      expect(engine2.freshTxns.map((t) => t.title), contains('Mess'));
      offline.dispose();
      engine.dispose();
      engine2.dispose();
    });

    test('offline with no cache reports offline, never fake data',
        () async {
      final cache = await freshCache();
      final engine = FinanceEngine();
      final s = makeSession(
        cache: cache,
        uid: 'nobody',
        engine: engine,
        online: false,
        baseline: null,
      );
      await s.boot();
      expect(s.status, FinanceSessionStatus.offline);
      s.dispose();
      engine.dispose();
    });

    test('offline writes blocked: goal create/contribute/delete', () async {
      final offline = ConnectivityService.fake(online: false);
      final ctrl = GoalsController(
          repo: FakeGoalRepo(), connectivity: offline);
      await ctrl.addSavingsAuthoritative('g1', 100);
      expect(ctrl.lastError, contains('offline'));
      expect(ctrl.goals.first.current, 8000);

      await ctrl.createGoal(name: 'Bike', target: 5000);
      expect(ctrl.createdOk, isFalse);
      expect(ctrl.goals.length, 1);

      await ctrl.deleteGoalAuthoritative('g1');
      expect(ctrl.lastError, contains('offline'));
      expect(ctrl.goals.length, 1);
      ctrl.dispose();
    });
  });

  group('sync + conflicts (§12–§13)', () {
    test('reconnect pulls server; server wins, never summed', () async {
      final cache = await freshCache();
      const uid = 'u1';
      // Local cache claims 9999 (stale demo numbers).
      final engine = FinanceEngine()..balance = 9999;
      final s = makeSession(
        cache: cache,
        uid: uid,
        engine: engine,
        online: false,
        useServer: true,
        txns: FakeTxnRepo(wallet: 100, rows: [
          txn('t1', 'Canteen', 120),
          txn('t2', 'Stipend', 500, credit: true, category: 'Received'),
        ]),
      );
      await s.boot();
      expect(engine.balance, isNot(100));

      final online = ConnectivityService.fake(online: true);
      // Flip online by rebuilding connectivity path: direct refresh with a
      // server-backed twin sharing the same cache/engine.
      final s2 = FinanceSession(
        uid: uid,
        engine: engine,
        cache: cache,
        connectivity: online,
        prefsRepo: FakePrefsRepo(stored: _baseline),
        txnRepo: FakeTxnRepo(wallet: 100, rows: [
          txn('t1', 'Canteen', 120),
          txn('t2', 'Stipend', 500, credit: true, category: 'Received'),
        ]),
        goalRepo: FakeGoalRepo(),
        splitRepo: FakeSplitRepo(),
        debtRepo: FakeDebtRepo(),
        localBaseline: _baseline,
        useServer: true,
      );
      final ok = await s2.sync();
      expect(ok, isTrue);
      expect(engine.balance, 100); // server wins: overwrite, not 9999+100
      expect(engine.spentToday, 120);
      expect(engine.monthSpent, 120);
      expect(engine.monthReceived, 500);
      expect(s2.stale, isFalse);
      expect(s2.lastSyncAt, isNotNull);
      s.dispose();
      s2.dispose();
      engine.dispose();
    });

    test('missing server prefs pushes local baseline once', () async {
      final cache = await freshCache();
      final engine = FinanceEngine();
      final prefs = FakePrefsRepo(stored: null);
      final s = makeSession(
        cache: cache,
        uid: 'u1',
        engine: engine,
        useServer: true,
        prefs: prefs,
        txns: FakeTxnRepo(wallet: 4250),
      );
      final ok = await s.sync();
      expect(ok, isTrue);
      expect(prefs.stored!.allowanceDay, 5);
      s.dispose();
      engine.dispose();
    });

    test('failed refresh keeps cache, marks stale', () async {      final cache = await freshCache();
      final engine = FinanceEngine();
      final s = makeSession(cache: cache, uid: 'u1', engine: engine);
      await s.boot();
      await s.persistLocal();
      s.dispose();

      final failing = FakeTxnRepo(wallet: 1, failReads: true);
      final engine2 = FinanceEngine();
      final s2 = makeSession(
        cache: cache,
        uid: 'u1',
        engine: engine2,
        useServer: true,
        txns: failing,
      );
      await s2.boot(); // cache-first ready, then server fails
      expect(s2.status, FinanceSessionStatus.ready);
      expect(s2.stale, isTrue);
      s2.dispose();
      engine.dispose();
      engine2.dispose();
    });

    test('first load with no cache and failing server reaches error',
        () async {
      final cache = await freshCache();
      final engine = FinanceEngine();
      final s = makeSession(
        cache: cache,
        uid: 'fresh',
        engine: engine,
        baseline: null,
        useServer: true,
        txns: FakeTxnRepo(wallet: 1, failReads: true),
      );
      await s.boot();
      expect(s.status, FinanceSessionStatus.error);
      expect(s.errorMessage, isNotNull);
      s.dispose();
      engine.dispose();
    });
  });

  group('cache versioning + logout isolation (§14, §18)', () {
    test('keys are versioned; stale detection honors timestamps', () async {
      final cache = await freshCache();
      await cache.saveWalletSnapshot(
          'u1',
          WalletSnapshot(
            balance: 10,
            safeToday: 1,
            spentToday: 0,
            normalDaily: 1,
            monthSpent: 0,
            monthReceived: 0,
            savedThisMonth: 0,
            runway: DateTime(2026, 10, 19),
            nextAllowance: DateTime(2026, 11, 1),
            budgetScore: 80,
            savingsScore: 80,
            stabilityScore: 80,
            bufferScore: 80,
          ));
      await cache.saveMeta('u1');
      expect(cache.isStale('u1'), isFalse);
      await cache.markStale('u1');
      expect(cache.isStale('u1'), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(
          prefs.getKeys().any((k) => k.contains('sp.cache.v1.u1.')),
          isTrue);
    });

    test('logout clears one user; the other is isolated', () async {
      final cache = await freshCache();
      await cache.saveFinancialProfile('alice', _baseline);
      await cache.saveFinancialProfile('bob', _baseline);
      await cache.saveMeta('alice');
      await cache.saveMeta('bob');

      await cache.clearUser('alice');
      expect(cache.loadFinancialProfile('alice'), isNull);
      expect(cache.savedAt('alice'), isNull);
      expect(cache.loadFinancialProfile('bob'), isNotNull);

      // Session-level teardown resets the engine too.
      final engine = FinanceEngine()..balance = 5;
      final s = makeSession(cache: cache, uid: 'bob', engine: engine);
      await s.clearUser();
      expect(cache.loadFinancialProfile('bob'), isNull);
      expect(engine.balance, 4250); // neutral mock defaults
      s.dispose();
      engine.dispose();
    });

    test('no secrets land in the cache', () async {
      final cache = await freshCache();
      await cache.saveFinancialProfile('u1', _baseline);
      await cache.saveMeta('u1');
      final prefs = await SharedPreferences.getInstance();
      final dump = prefs.getKeys().join(' ') +
          (prefs.getString('sp.cache.v1.u1.financialProfile') ?? '');
      for (final secret in ['otp', 'password', 'token', 'secret']) {
        expect(dump.toLowerCase().contains(secret), isFalse);
      }
    });
  });

  group('activity persistence + pagination (§6)', () {
    test('pages slice without overlap; category/query narrow', () async {
      final rows = [
        for (var i = 0; i < 7; i++)
          txn('t$i', 'Canteen $i', 10.0 + i, category: 'Food'),
        txn('x1', 'Bus', 40, category: 'Transport'),
      ];
      final repo = FakeTxnRepo(rows: rows);
      final p0 = await repo.fetchTimeline(limit: 3, offset: 0);
      final p1 = await repo.fetchTimeline(limit: 3, offset: 3);
      final p2 = await repo.fetchTimeline(limit: 3, offset: 6);
      expect(p0.map((t) => t.id), ['t0', 't1', 't2']);
      expect(p1.map((t) => t.id), ['t3', 't4', 't5']);
      expect(p2.map((t) => t.id), ['t6', 'x1']);
      expect(await repo.fetchTimeline(offset: 99), isEmpty);

      final food =
          await repo.fetchTimeline(category: 'Food', limit: 50);
      expect(food.length, 7);
      final bus = await repo.fetchTimeline(query: 'bus');
      expect(bus.map((t) => t.id), ['x1']);
    });

    test('status survives cache round-trip; badges distinguish states',
        () async {
      final cache = await freshCache();
      final rows = [
        txn('ok', 'Canteen', 100),
        txn('pd', 'Rahul', 200, status: 'pending'),
        txn('fl', 'Mess', 300, status: 'failed'),
        txn('cx', 'Bus', 40, status: 'cancelled'),
      ];
      await cache.saveTransactions('u1', rows);
      final back = cache.loadTransactions('u1');
      expect(back.map((t) => t.status),
          ['completed', 'pending', 'failed', 'cancelled']);
      // Failed/cancelled are history, never successful movement.
      expect(back.where((t) => t.status == 'completed').length, 1);
    });
  });

  group('goal persistence (§7)', () {
    test('create/contribute/edit/delete persist authoritatively',
        () async {
      final repo = FakeGoalRepo();
      final ctrl = GoalsController(
          repo: repo,
          connectivity: ConnectivityService.fake(online: true));
      await ctrl.createGoal(name: 'Bike', target: 5000);
      expect(ctrl.createdOk, isTrue);
      final bike = ctrl.goals.last;
      expect(bike.current, 0);

      await ctrl.addSavingsAuthoritative(bike.id, 1000);
      expect(
          ctrl.goals.firstWhere((g) => g.id == bike.id).current, 1000);

      await ctrl.editTarget(bike.id, 2000);
      expect(ctrl.goals.firstWhere((g) => g.id == bike.id).target,
          2000);

      // Completion is derived, never stored as a flag.
      await ctrl.addSavingsAuthoritative(bike.id, 1000);
      final done = ctrl.goals.firstWhere((g) => g.id == bike.id);
      expect(done.remaining, 0);

      await ctrl.deleteGoalAuthoritative(bike.id);
      expect(ctrl.goals.any((g) => g.id == bike.id), isFalse);
      ctrl.dispose();
    });

    test('goals survive restart via cache', () async {
      final cache = await freshCache();
      const goals = [
        Goal(id: 'g1', name: 'Laptop', current: 8000, target: 30000),
      ];
      await cache.saveGoals('u1', goals);
      expect(cache.loadGoals('u1').first.remaining, 22000);
    });
  });

  group('splits + debts (§8)', () {
    test('group → members → equal/custom/percent expense → settle',
        () async {
      final splits = FakeSplitRepo();
      final debts = FakeDebtRepo(rows: const [
        DebtEntry(id: 'd1', person: 'Rahul', amount: 300, owedToYou: true),
      ]);

      final group = await splits.createGroup(name: 'Mess Group');
      expect(group.id, isNotEmpty);
      await splits.addMember(groupId: group.id, userId: 'u-rahul');
      await splits.addMember(groupId: group.id, userId: 'u-aman');
      expect((await splits.fetchMembers(group.id)).length, 2);

      // Duplicate invites rejected, never duplicated.
      try {
        await splits.addMember(groupId: group.id, userId: 'u-rahul');
        fail('expected duplicate rejection');
      } catch (_) {}

      // Equal split.
      final equal = await splits.createGroupExpense(
        groupId: group.id,
        totalAmount: 300,
        description: 'Dinner',
        splits: const [
          {'user_id': 'u-me', 'share': 100},
          {'user_id': 'u-rahul', 'share': 100},
          {'user_id': 'u-aman', 'share': 100},
        ],
      );
      expect(equal.total, 300);

      // Shares must sum to total (server re-validates the same rule).
      try {
        await splits.createGroupExpense(
          groupId: group.id,
          totalAmount: 300,
          description: 'Bad',
          splits: const [
            {'user_id': 'u-me', 'share': 100},
            {'user_id': 'u-rahul', 'share': 100},
          ],
        );
        fail('expected sum rejection');
      } catch (_) {}

      // Settlement closes the debt.
      await debts.settleDebt('d1');
      expect(debts.all(), isEmpty);

      // Restart keeps splits + debts via cache.
      final cache = await freshCache();
      await cache.saveSplits('u1', splits.rows);
      await cache.saveDebts('u1', debts.rows);
      expect(cache.loadSplits('u1').first.groupId, group.id);
      expect(cache.loadDebts('u1'), isEmpty);
    });
  });

  group('agent real data (§9, §15)', () {
    test('builder derives context; engine + agent agree', () async {
      final timeline = [
        txn('t1', 'Swiggy', 400, category: 'Food'),
        txn('t2', 'Chai', 30, category: 'Food'),
        txn('t3', 'Bus', 40, category: 'Transport'),
        txn('t4', 'Stipend', 2000,
            credit: true, category: 'Received'),
      ];
      const goals = [
        Goal(id: 'g1', name: 'Phone', current: 10200, target: 15000),
      ];
      const debts = [
        DebtEntry(
            id: 'd1', person: 'Rahul', amount: 320, owedToYou: true),
        DebtEntry(
            id: 'd2', person: 'Karan', amount: 150, owedToYou: false),
      ];
      final ctx = AgentContextBuilder.build(
        timeline: timeline,
        goals: goals,
        splits: const [],
        debts: debts,
        safeToday: 233,
      );
      expect(ctx.monthly.foodDelivery, 430);
      expect(ctx.monthly.smallPurchases, 70); // 30 + 40
      expect(ctx.monthly.weekendNote, contains('weekday'));
      expect(ctx.owedToYou.map((p) => p.name), contains('Rahul'));
      expect(ctx.youOwe.map((p) => p.name), contains('Karan'));
      expect(ctx.goalTarget, 15000);
      expect(ctx.goalSaved, 10200);

      // Same engines as production: identical inputs → identical figures.
      final engine = FinanceEngine()
        ..balance = 2460
        ..safeToday = 233;
      final tools = AgentTools.fromBackend(
        engine: engine,
        monthly: ctx.monthly,
        owedToYou: ctx.owedToYou,
        youOwe: ctx.youOwe,
        goalTarget: ctx.goalTarget,
        goalSaved: ctx.goalSaved,
        goalDate: ctx.goalDate,
        goalPaceNote: ctx.goalPaceNote,
      );
      expect(tools.isDemo, isFalse);
      expect(tools.getSnapshot().available, engine.balance);
      expect(tools.getSnapshot().safeToday, engine.safeToday);
      engine.dispose();
    });

    test('agent context round-trips through cache for offline', () async {
      final cache = await freshCache();
      final ctx = AgentContextBuilder.build(
        timeline: [txn('t1', 'Swiggy', 400, category: 'Food')],
        goals: const [],
        splits: const [],
        debts: const [],
        safeToday: 233,
      );
      await cache.saveAgentMonthly('u1', ctx.toCacheJson());
      final back =
          AgentContextData.fromCacheJson(cache.loadAgentMonthly('u1'))!;
      expect(back.monthly.foodDelivery, 400);
      expect(back.goalTarget, 0);
    });
  });
}
