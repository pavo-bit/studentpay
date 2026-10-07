import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../features/shared/models.dart';
import 'secure_store.dart';

/// Versioned per-user local projection cache.
///
/// Authority model:
/// - Supabase/Postgres = persistent financial authority (when configured).
/// - SessionStore + this cache = demo-mode authority (no backend).
/// - FinanceEngine = deterministic calculator, never storage.
///
/// The cache stores display-level financial data ONLY: preferences inputs,
/// engine numeric snapshots, recent session transactions, goals, splits,
/// debts and agent context. It NEVER stores authentication secrets, OTPs,
/// passwords or tokens.
///
/// Storage note: SharedPreferences is not encrypted. Sensitive financial
/// figures are stored as plain display values — the same values already
/// visible on screen. Device-level protection (lock screen, encrypted
/// filesystem) is the boundary; a rooted/jailbroken device is out of scope.
class FinanceCache {
  /// Bump to invalidate every cached section on schema changes.
  static const int schemaVersion = 1;

  /// Sections older than this are reported stale.
  static const Duration staleAfter = Duration(minutes: 5);

  /// Session-written transactions retained for restart hydration.
  static const int maxTransactions = 50;

  final SharedPreferences prefs;

  /// Encrypted tier for sensitive sections (wallet, transactions,
  /// financial profile, goals, splits, debts, agent context). Null in
  /// tests and on platforms without a keystore — the cache then stays on
  /// SharedPreferences and reports [usesEncryption] == false honestly.
  final SecureStore? secure;

  FinanceCache(this.prefs, {this.secure});

  /// True only when sensitive sections actually encrypt at rest.
  bool get usesEncryption => secure?.isEncryptedStore ?? false;

  /// True when sensitive sections go through the secure tier at all
  /// (production secure store or in-memory test double).
  bool get usesSecureTier => secure != null;

  static Future<FinanceCache> load({SecureStore? secure}) async {
    final prefs = await SharedPreferences.getInstance();
    return FinanceCache(prefs, secure: secure);
  }

  /// Test/seeding constructor.
  FinanceCache.debug(this.prefs, {this.secure});

  static String _key(String uid, String section) =>
      'sp.cache.v$schemaVersion.$uid.$section';

  static bool _belongsTo(String key, String uid) {
    // Segments: sp.cache.v<schema>.<uid>.<section>. The uid segment must
    // match exactly — prefix matching alone would wipe every user.
    final parts = key.split('.');
    return parts.length >= 5 &&
        parts[0] == 'sp' &&
        parts[1] == 'cache' &&
        parts[2].startsWith('v') &&
        parts[3] == uid;
  }

  Future<void> saveSection(
    String uid,
    String section,
    Map<String, dynamic> json,
  ) {
    return prefs.setString(_key(uid, section), jsonEncode(json));
  }

  Map<String, dynamic>? loadSection(String uid, String section) {
    switch (prefs.getString(_key(uid, section))) {
      case null || '':
        return null;
      case final raw:
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) return decoded;
          return null;
        } catch (_) {
          return null;
        }
    }
  }

  // ---------- encrypted tier (sensitive sections) ----------

  /// Writes a sensitive section through the secure tier when present
  /// (deleting any plaintext twin = migration), else SharedPreferences.
  Future<void> saveSensitive(
    String uid,
    String section,
    Map<String, dynamic> json,
  ) async {
    final s = secure;
    if (s == null) {
      return saveSection(uid, section, json);
    }
    await s.write(_key(uid, section), jsonEncode(json));
    await prefs.remove(_key(uid, section));
  }

  /// Reads a sensitive section: secure tier first, plaintext fallback
  /// (pre-migration data), else null.
  Future<Map<String, dynamic>?> loadSensitive(
      String uid, String section) async {
    final s = secure;
    if (s != null) {
      try {
        final raw = await s.read(_key(uid, section));
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map<String, dynamic>) return decoded;
        }
      } catch (_) {
        // Fall through to plaintext legacy.
      }
    }
    return loadSection(uid, section);
  }

  Future<void> saveWalletSnapshotSecure(String uid, WalletSnapshot s) =>
      saveSensitive(uid, 'wallet', s.toJson());

  Future<WalletSnapshot?> loadWalletSnapshotSecure(String uid) async {
    final m = await loadSensitive(uid, 'wallet');
    if (m == null) return null;
    try {
      return WalletSnapshot.fromJson(m);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveTransactionsSecure(
          String uid, List<ActivityTxn> txns) =>
      saveSensitive(uid, 'transactions', {
        'items': [
          for (final t in txns.take(maxTransactions)) activityTxnToJson(t)
        ],
      });

  Future<List<ActivityTxn>> loadTransactionsSecure(String uid) async {
    final m = await loadSensitive(uid, 'transactions');
    final items = m?['items'];
    if (items is! List) return const [];
    final out = <ActivityTxn>[];
    for (final e in items) {
      if (e is Map<String, dynamic>) {
        final t = activityTxnFromJson(e);
        if (t != null) out.add(t);
      }
    }
    return out;
  }

  Future<void> saveFinancialProfileSecure(
          String uid, FinancialProfile p) =>
      saveSensitive(uid, 'financialProfile', {
        'monthlyIncome': p.monthlyIncome,
        'fixedCommitments': p.fixedCommitments,
        'savingsTarget': p.savingsTarget,
        'currentBalance': p.currentBalance,
        'allowanceDay': p.allowanceDay,
      });

  Future<FinancialProfile?> loadFinancialProfileSecure(String uid) async {
    final m = await loadSensitive(uid, 'financialProfile');
    if (m == null) return null;
    return FinancialProfile(
      monthlyIncome: (m['monthlyIncome'] as num?)?.toDouble() ?? 0,
      fixedCommitments: (m['fixedCommitments'] as num?)?.toDouble() ?? 0,
      savingsTarget: (m['savingsTarget'] as num?)?.toDouble() ?? 0,
      currentBalance: (m['currentBalance'] as num?)?.toDouble() ?? 0,
      allowanceDay: ((m['allowanceDay'] as num?)?.toInt() ?? 1).clamp(1, 28),
    );
  }

  /// Removes every cached section for [uid] from BOTH tiers, across all
  /// schema versions. Called on logout and account deletion so User A
  /// never leaks into B.
  Future<void> clearUser(String uid) async {
    final doomed = prefs
        .getKeys()
        .where((k) => _belongsTo(k, uid))
        .toList();
    for (final k in doomed) {
      await prefs.remove(k);
    }
    final s = secure;
    if (s != null) {
      try {
        final all = await s.readAll();
        for (final k in all.keys) {
          if (_belongsTo(k, uid)) await s.delete(k);
        }
      } catch (_) {
        // Best-effort: plaintext keys above are already gone.
      }
    }
  }

  // ---------- meta ----------

  Future<void> saveMeta(
    String uid, {
    DateTime? savedAt,
    String? serverRevision,
  }) {
    final meta = <String, dynamic>{
      'schema': schemaVersion,
      'savedAt': (savedAt ?? DateTime.now()).toIso8601String(),
    };
    if (serverRevision != null) {
      meta['serverRevision'] = serverRevision;
    }
    return saveSection(uid, 'meta', meta);
  }

  DateTime? savedAt(String uid) {
    final meta = loadSection(uid, 'meta');
    final raw = meta?['savedAt'] as String?;
    return raw == null ? null : DateTime.tryParse(raw);
  }

  String? serverRevision(String uid) {
    final meta = loadSection(uid, 'meta');
    return meta?['serverRevision'] as String?;
  }

  /// True when no usable snapshot exists or the snapshot is older than
  /// [staleAfter]. The UI surfaces this; numbers stay visible but labelled.
  bool isStale(String uid, {DateTime? now}) {
    final at = savedAt(uid);
    if (at == null) return true;
    return (now ?? DateTime.now()).difference(at) > staleAfter;
  }

  /// Marks cached data stale without deleting it (e.g. failed refresh).
  Future<void> markStale(String uid) async {
    final meta = loadSection(uid, 'meta') ?? {'schema': schemaVersion};
    meta['savedAt'] = DateTime.now()
        .subtract(staleAfter + const Duration(seconds: 1))
        .toIso8601String();
    await saveSection(uid, 'meta', meta);
  }

  // ---------- typed sections ----------

  Future<void> saveFinancialProfile(String uid, FinancialProfile p) {
    return saveSection(uid, 'financialProfile', {
      'monthlyIncome': p.monthlyIncome,
      'fixedCommitments': p.fixedCommitments,
      'savingsTarget': p.savingsTarget,
      'currentBalance': p.currentBalance,
      'allowanceDay': p.allowanceDay,
    });
  }

  FinancialProfile? loadFinancialProfile(String uid) {
    final m = loadSection(uid, 'financialProfile');
    if (m == null) return null;
    return FinancialProfile(
      monthlyIncome: (m['monthlyIncome'] as num?)?.toDouble() ?? 0,
      fixedCommitments: (m['fixedCommitments'] as num?)?.toDouble() ?? 0,
      savingsTarget: (m['savingsTarget'] as num?)?.toDouble() ?? 0,
      currentBalance: (m['currentBalance'] as num?)?.toDouble() ?? 0,
      allowanceDay: ((m['allowanceDay'] as num?)?.toInt() ?? 1).clamp(1, 28),
    );
  }

  Future<void> saveWalletSnapshot(String uid, WalletSnapshot s) {
    return saveSection(uid, 'wallet', s.toJson());
  }

  WalletSnapshot? loadWalletSnapshot(String uid) {
    final m = loadSection(uid, 'wallet');
    if (m == null) return null;
    try {
      return WalletSnapshot.fromJson(m);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveTransactions(String uid, List<ActivityTxn> txns) {
    final capped = txns.take(maxTransactions).toList();
    return saveSection(uid, 'transactions', {
      'items': [for (final t in capped) activityTxnToJson(t)],
    });
  }

  List<ActivityTxn> loadTransactions(String uid) {
    final m = loadSection(uid, 'transactions');
    final items = m?['items'];
    if (items is! List) return const [];
    final out = <ActivityTxn>[];
    for (final e in items) {
      if (e is Map<String, dynamic>) {
        final t = activityTxnFromJson(e);
        if (t != null) out.add(t);
      }
    }
    return out;
  }

  Future<void> saveGoals(String uid, List<Goal> goals) {
    return saveSection(uid, 'goals', {
      'items': [for (final g in goals) goalToJson(g)],
    });
  }

  List<Goal> loadGoals(String uid) {
    final m = loadSection(uid, 'goals');
    final items = m?['items'];
    if (items is! List) return const [];
    final out = <Goal>[];
    for (final e in items) {
      if (e is Map<String, dynamic>) {
        final g = goalFromJson(e);
        if (g != null) out.add(g);
      }
    }
    return out;
  }

  Future<void> saveSplits(String uid, List<SplitExpense> splits) {
    return saveSection(uid, 'splits', {
      'items': [for (final s in splits) splitToJson(s)],
    });
  }

  List<SplitExpense> loadSplits(String uid) {
    final m = loadSection(uid, 'splits');
    final items = m?['items'];
    if (items is! List) return const [];
    final out = <SplitExpense>[];
    for (final e in items) {
      if (e is Map<String, dynamic>) {
        final s = splitFromJson(e);
        if (s != null) out.add(s);
      }
    }
    return out;
  }

  Future<void> saveDebts(String uid, List<DebtEntry> debts) {
    return saveSection(uid, 'debts', {
      'items': [for (final d in debts) debtToJson(d)],
    });
  }

  List<DebtEntry> loadDebts(String uid) {
    final m = loadSection(uid, 'debts');
    final items = m?['items'];
    if (items is! List) return const [];
    final out = <DebtEntry>[];
    for (final e in items) {
      if (e is Map<String, dynamic>) {
        final d = debtFromJson(e);
        if (d != null) out.add(d);
      }
    }
    return out;
  }

  Future<void> saveAgentMonthly(
      String uid, Map<String, dynamic> monthly) {
    return saveSection(uid, 'agentMonthly', monthly);
  }

  Map<String, dynamic>? loadAgentMonthly(String uid) {
    return loadSection(uid, 'agentMonthly');
  }
}

/// Engine numeric snapshot: everything [FinanceEngine.hydrate] needs.
/// Balance is ledger truth mirrored from the wallet; derived values
/// (safe/runway) are recomputed by the engine from preferences.
class WalletSnapshot {
  final double balance;
  final double safeToday;
  final double spentToday;
  final double normalDaily;
  final double monthSpent;
  final double monthReceived;
  final double savedThisMonth;
  final DateTime runway;
  final DateTime nextAllowance;
  final int budgetScore;
  final int savingsScore;
  final int stabilityScore;
  final int bufferScore;

  const WalletSnapshot({
    required this.balance,
    required this.safeToday,
    required this.spentToday,
    required this.normalDaily,
    required this.monthSpent,
    required this.monthReceived,
    required this.savedThisMonth,
    required this.runway,
    required this.nextAllowance,
    required this.budgetScore,
    required this.savingsScore,
    required this.stabilityScore,
    required this.bufferScore,
  });

  Map<String, dynamic> toJson() => {
        'balance': balance,
        'safeToday': safeToday,
        'spentToday': spentToday,
        'normalDaily': normalDaily,
        'monthSpent': monthSpent,
        'monthReceived': monthReceived,
        'savedThisMonth': savedThisMonth,
        'runway': runway.toIso8601String(),
        'nextAllowance': nextAllowance.toIso8601String(),
        'budgetScore': budgetScore,
        'savingsScore': savingsScore,
        'stabilityScore': stabilityScore,
        'bufferScore': bufferScore,
      };

  factory WalletSnapshot.fromJson(Map<String, dynamic> m) {
    double dec(String k) => (m[k] as num?)?.toDouble() ?? 0;
    int score(String k) =>
        ((m[k] as num?)?.toInt() ?? 75).clamp(0, 100);
    return WalletSnapshot(
      balance: dec('balance'),
      safeToday: dec('safeToday'),
      spentToday: dec('spentToday'),
      normalDaily: dec('normalDaily'),
      monthSpent: dec('monthSpent'),
      monthReceived: dec('monthReceived'),
      savedThisMonth: dec('savedThisMonth'),
      runway: DateTime.tryParse(m['runway'] as String? ?? '') ??
          DateTime(2026, 10, 19),
      nextAllowance: DateTime.tryParse(
              m['nextAllowance'] as String? ?? '') ??
          DateTime(2026, 11, 1),
      budgetScore: score('budgetScore'),
      savingsScore: score('savingsScore'),
      stabilityScore: score('stabilityScore'),
      bufferScore: score('bufferScore'),
    );
  }
}

// ---------- model converters (cache-local; models stay SQL-free) ----------

Map<String, dynamic> activityTxnToJson(ActivityTxn t) => {
      'id': t.id,
      'title': t.title,
      'category': t.category,
      'dayGroup': t.dayGroup,
      'timeLabel': t.timeLabel,
      'amount': t.amount,
      'isCredit': t.isCredit,
      'method': t.method,
      'reference': t.reference,
      'balanceAfter': t.balanceAfter,
      'safeAfter': t.safeAfter,
      'status': t.status,
    };

ActivityTxn? activityTxnFromJson(Map<String, dynamic> m) {
  try {
    return ActivityTxn(
      id: m['id'] as String,
      title: (m['title'] as String?) ?? 'Transaction',
      category: (m['category'] as String?) ?? 'Other',
      dayGroup: (m['dayGroup'] as String?) ?? 'Today',
      timeLabel: (m['timeLabel'] as String?) ?? '',
      amount: ((m['amount'] as num?) ?? 0).toDouble(),
      isCredit: (m['isCredit'] as bool?) ?? false,
      method: (m['method'] as String?) ?? 'Studentpe',
      reference: (m['reference'] as String?) ?? '',
      balanceAfter: ((m['balanceAfter'] as num?) ?? 0).toDouble(),
      safeAfter: ((m['safeAfter'] as num?) ?? 0).toDouble(),
      status: (m['status'] as String?) ?? 'completed',
    );
  } catch (_) {
    return null;
  }
}

Map<String, dynamic> goalToJson(Goal g) => {
      'id': g.id,
      'name': g.name,
      'current': g.current,
      'target': g.target,
      'targetDateLabel': g.targetDateLabel,
      'iconName': g.iconName,
    };

Goal? goalFromJson(Map<String, dynamic> m) {
  try {
    return Goal(
      id: m['id'] as String,
      name: (m['name'] as String?) ?? 'Goal',
      current: ((m['current'] as num?) ?? 0).toDouble(),
      target: ((m['target'] as num?) ?? 1).toDouble(),
      targetDateLabel: m['targetDateLabel'] as String?,
      iconName: (m['iconName'] as String?) ?? 'savings',
    );
  } catch (_) {
    return null;
  }
}

Map<String, dynamic> splitToJson(SplitExpense s) => {
      'id': s.id,
      'title': s.title,
      'total': s.total,
      'paidByYou': s.paidByYou,
      'yourShare': s.yourShare,
      'groupId': s.groupId,
      'participants': [
        for (final p in s.participants)
          {'name': p.name, 'share': p.share, 'settled': p.settled},
      ],
    };

SplitExpense? splitFromJson(Map<String, dynamic> m) {
  try {
    final parts = <SplitParticipant>[];
    final raw = m['participants'];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map<String, dynamic>) {
          parts.add(SplitParticipant(
            name: (e['name'] as String?) ?? '?',
            share: ((e['share'] as num?) ?? 0).toDouble(),
            settled: (e['settled'] as bool?) ?? false,
          ));
        }
      }
    }
    return SplitExpense(
      id: m['id'] as String,
      title: (m['title'] as String?) ?? 'Shared expense',
      total: ((m['total'] as num?) ?? 0).toDouble(),
      paidByYou: ((m['paidByYou'] as num?) ?? 0).toDouble(),
      yourShare: ((m['yourShare'] as num?) ?? 0).toDouble(),
      groupId: m['groupId'] as String?,
      participants: parts,
    );
  } catch (_) {
    return null;
  }
}

Map<String, dynamic> debtToJson(DebtEntry d) => {
      'id': d.id,
      'person': d.person,
      'amount': d.amount,
      'owedToYou': d.owedToYou,
      'dueLabel': d.dueLabel,
    };

DebtEntry? debtFromJson(Map<String, dynamic> m) {
  try {
    return DebtEntry(
      id: m['id'] as String,
      person: (m['person'] as String?) ?? '?',
      amount: ((m['amount'] as num?) ?? 0).toDouble(),
      owedToYou: (m['owedToYou'] as bool?) ?? false,
      dueLabel: m['dueLabel'] as String?,
    );
  } catch (_) {
    return null;
  }
}
