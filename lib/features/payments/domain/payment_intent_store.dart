import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Durable journal of in-flight payment intents, per user.
///
/// Written when an execution reaches PROCESSING, removed on terminal
/// outcomes (success/failed/cancelled), KEPT on pending/unconfirmed.
/// After a crash + restart, [loadAll] hands the intents to
/// [PaymentService.recoverUnresolved] which resolves each via
/// [resolveUnknown] — never by creating a fresh payment.
///
/// Journal rows are routing facts (ids, keys, amounts, recipients), never
/// secrets. The authoritative backend remains the dedupe authority; this
/// journal only guarantees nothing is forgotten across a restart.
class PaymentIntentJournal {
  static const int maxEntries = 50;

  final SharedPreferences prefs;

  PaymentIntentJournal(this.prefs);

  static String _key(String uid) => 'sp.payments.$uid.inflight';

  Future<List<Map<String, dynamic>>> loadAll(String uid) async {
    try {
      final raw = prefs.getString(_key(uid));
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final e in decoded)
          if (e is Map<String, dynamic>) e,
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> record(String uid, Map<String, dynamic> intent) async {
    final all = await loadAll(uid);
    final next = [
      intent,
      for (final e in all)
        if (e['idempotencyKey'] != intent['idempotencyKey']) e,
    ].take(maxEntries).toList();
    await prefs.setString(_key(uid), jsonEncode(next));
  }

  Future<void> remove(String uid, String idempotencyKey) async {
    final all = await loadAll(uid);
    final next = [
      for (final e in all)
        if (e['idempotencyKey'] != idempotencyKey) e,
    ];
    if (next.length == all.length) return;
    if (next.isEmpty) {
      await prefs.remove(_key(uid));
    } else {
      await prefs.setString(_key(uid), jsonEncode(next));
    }
  }

  /// Drops the whole journal for [uid]. Used on logout so a new user on
  /// the same device never sees (or resolves) another user's intents.
  Future<void> clearUser(String uid) => prefs.remove(_key(uid));
}
