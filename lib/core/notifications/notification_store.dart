import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_notification.dart';

/// Per-user notification persistence: delivery history (capped), daily
/// counters, snooze and mute state. Device-local, namespaced per uid —
/// cleared on logout via [clearUser] like every other per-user store.
class NotificationStore {
  static const int maxHistory = 100;

  final SharedPreferences prefs;
  NotificationStore(this.prefs);

  static String _key(String uid, String section) =>
      'sp.notif.$uid.$section';

  Future<List<DeliveredNotification>> history(String uid) async {
    try {
      final raw = prefs.getString(_key(uid, 'history'));
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final e in decoded)
          if (e is Map<String, dynamic>)
            ...[DeliveredNotification.fromJson(e)].whereType<
                DeliveredNotification>(),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> record(
      String uid, DeliveredNotification n) async {
    final all = await history(uid);
    final next = [n, ...all].take(maxHistory).toList();
    await prefs.setString(
      _key(uid, 'history'),
      jsonEncode([for (final e in next) e.toJson()]),
    );
    if (!n.skipped) {
      await _bumpDayCount(uid, n.deliveredAt);
    }
  }

  Future<int> deliveredToday(String uid, {DateTime? now}) async {
    final day = _dayKey(now ?? DateTime.now());
    return prefs.getInt(_key(uid, 'day.$day')) ?? 0;
  }

  Future<void> _bumpDayCount(String uid, DateTime at) async {
    final k = _key(uid, 'day.${_dayKey(at)}');
    await prefs.setInt(k, (prefs.getInt(k) ?? 0) + 1);
  }

  static String _dayKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  Future<DateTime?> lastDeliveredAt(String uid, String key) async {
    final all = await history(uid);
    for (final e in all) {
      if (e.key == key && !e.skipped) return e.deliveredAt;
    }
    return null;
  }

  Future<DateTime?> snoozedUntil(String uid, String key) async {
    final raw = prefs.getString(_key(uid, 'snooze.$key'));
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> snooze(
      String uid, String key, Duration duration,
      {DateTime? now}) async {
    final until = (now ?? DateTime.now()).add(duration);
    await prefs.setString(
        _key(uid, 'snooze.$key'), until.toIso8601String());
  }

  Future<bool> isMuted(String uid, String key) async =>
      prefs.getBool(_key(uid, 'mute.$key')) ?? false;

  Future<void> setMuted(String uid, String key, bool muted) async =>
      prefs.setBool(_key(uid, 'mute.$key'), muted);

  /// Drops history, counters, snooze and mute state for [uid].
  Future<void> clearUser(String uid) async {
    final prefix = 'sp.notif.$uid.';
    final doomed = prefs
        .getKeys()
        .where((k) => k.startsWith(prefix))
        .toList();
    for (final k in doomed) {
      await prefs.remove(k);
    }
  }
}
