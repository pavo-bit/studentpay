import 'dart:async';

import '../../features/profile/data/profile_models.dart';
import '../../features/shared/models.dart';
import 'app_notification.dart';
import 'notification_policy.dart';
import 'notification_provider.dart';
import 'notification_store.dart';
import 'proactive_alerts.dart';

/// Delivery outcome per alert — recorded in history either way so "sent"
/// is never claimed without an actual provider call.
enum HubDecision { delivered, skipped }

class HubResult {
  final AppAlert alert;
  final HubDecision decision;
  final String? reason;
  const HubResult(this.alert, this.decision, [this.reason]);
}

/// Orchestrates deterministic evaluation → policy gating → real delivery
/// → persisted history. The hub never invents alerts and never bypasses
/// prefs, quiet hours, caps, dedupe, snooze or mute.
///
/// Deep links are allow-listed (`studentpe://home|pay|activity|goals`);
/// anything else is dropped, never executed as a URL.
class NotificationHub {
  static const allowedRoutes = {
    'studentpe://home',
    'studentpe://pay',
    'studentpe://activity',
    'studentpe://goals',
  };

  final NotificationProvider provider;
  final NotificationStore store;
  final Future<NotificationPrefs> Function(String uid) loadPrefs;

  int _idSeq = 0;
  final StreamController<String> _deepLinks =
      StreamController<String>.broadcast();

  /// Payloads tapped by the user, filtered to known routes.
  Stream<String> get deepLinks => _deepLinks.stream;

  NotificationHub({
    required this.provider,
    required this.store,
    required this.loadPrefs,
  });

  Future<bool> initialize() async {
    try {
      return await provider.initialize(onSelect: (payload) {
        if (payload != null && allowedRoutes.contains(payload)) {
          _deepLinks.add(payload);
        }
      });
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestPermission() async {
    try {
      return await provider.requestPermission();
    } catch (_) {
      return false;
    }
  }

  /// Evaluates alerts from verified inputs and delivers the allowed ones.
  /// Returns per-alert decisions; failures deliver nothing and record
  /// nothing as delivered.
  Future<List<HubResult>> evaluateAndNotify({
    required String uid,
    required double balance,
    required double safeToday,
    required double spentToday,
    required double normalDaily,
    required DateTime runway,
    required double monthSpent,
    required double monthlyIncome,
    required double fixedCommitments,
    required double savingsTarget,
    required int allowanceDay,
    required double savedThisMonth,
    required List<Goal> goals,
    required List<DebtEntry> debts,
    DateTime? now,
  }) async {
    final at = now ?? DateTime.now();
    final prefs = await loadPrefs(uid);
    final alerts = ProactiveAlertEngine.evaluate(
      balance: balance,
      safeToday: safeToday,
      spentToday: spentToday,
      normalDaily: normalDaily,
      runway: runway,
      monthSpent: monthSpent,
      monthlyIncome: monthlyIncome,
      fixedCommitments: fixedCommitments,
      savingsTarget: savingsTarget,
      allowanceDay: allowanceDay,
      savedThisMonth: savedThisMonth,
      goals: goals,
      debts: debts,
      now: at,
    );
    final out = <HubResult>[];
    for (final alert in alerts) {
      out.add(await _deliver(uid, alert, prefs, at));
    }
    return out;
  }

  Future<HubResult> _deliver(
    String uid,
    AppAlert alert,
    NotificationPrefs prefs,
    DateTime at,
  ) async {
    Future<HubResult> skip(String reason) async {
      await store.record(
          uid,
          DeliveredNotification(
            key: alert.key,
            title: alert.title,
            body: alert.body,
            deepLink: alert.deepLink,
            deliveredAt: at,
            skipped: true,
            skipReason: reason,
          ));
      return HubResult(alert, HubDecision.skipped, reason);
    }

    if (!allowedRoutes.contains(alert.deepLink)) {
      return skip('unroutable_link');
    }
    final permitted = await provider.areEnabled;
    if (!permitted) return skip('permission_denied');
    final reason = NotificationPolicy.blockedReason(
      alert: alert,
      prefs: prefs,
      now: at,
      deliveredToday: await store.deliveredToday(uid, now: at),
      lastDeliveredAt: await store.lastDeliveredAt(uid, alert.key),
      snoozedUntil: await store.snoozedUntil(uid, alert.key),
      muted: await store.isMuted(uid, alert.key),
    );
    if (reason != null) return skip(reason);
    try {
      await provider.show(
        id: (++_idSeq) & 0x7fffffff,
        title: alert.title,
        body: alert.body,
        payload: alert.deepLink,
      );
    } catch (_) {
      // Provider failure is not delivery: record nothing as delivered.
      return HubResult(alert, HubDecision.skipped, 'provider_error');
    }
    await store.record(
        uid,
        DeliveredNotification(
          key: alert.key,
          title: alert.title,
          body: alert.body,
          deepLink: alert.deepLink,
          deliveredAt: at,
        ));
    return HubResult(alert, HubDecision.delivered);
  }

  void dispose() => _deepLinks.close();
}
