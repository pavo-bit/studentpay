import '../../features/profile/data/profile_models.dart';
import 'app_notification.dart';

/// Pure delivery policy: quiet hours, daily cap, dedupe window, snooze,
/// mute. No I/O, no clocks beyond explicit [now] — fully unit-testable.
/// All windows/counts come from [NotificationPrefs]; security-critical
/// notifications bypass this file entirely (always on).
abstract final class NotificationPolicy {
  /// Minimum gap before the same alert key may notify again.
  static const Duration dedupeWindow = Duration(hours: 6);

  /// True when [now] falls inside the user's quiet window.
  /// Overnight windows (e.g. 23:00 → 08:00) wrap past midnight.
  static bool inQuietHours(DateTime now, NotificationPrefs prefs) {
    final mins = now.hour * 60 + now.minute;
    final start = prefs.quietStartMinutes;
    final end = prefs.quietEndMinutes;
    if (start == end) return false;
    if (start < end) return mins >= start && mins < end;
    return mins >= start || mins < end;
  }

  /// Per-kind preference toggle.
  static bool kindEnabled(AppAlertKind kind, NotificationPrefs prefs) {
    switch (kind) {
      case AppAlertKind.heavySpending:
        return prefs.heavySpending;
      case AppAlertKind.budgetWarning:
        return prefs.budgetWarnings;
      case AppAlertKind.runwayRisk:
        return prefs.budgetWarnings;
      case AppAlertKind.goalAtRisk:
        return prefs.goalReminders;
      case AppAlertKind.debtAging:
        return prefs.groupReminders;
      case AppAlertKind.recurringDue:
        return prefs.budgetWarnings;
      case AppAlertKind.weeklyReview:
        return prefs.weeklyReview;
      case AppAlertKind.monthEndRisk:
        return prefs.budgetWarnings;
    }
  }

  /// Full gate. Returns null when delivery may proceed, else the reason.
  /// Evaluation order is cheapest-first; reasons are user-safe strings
  /// (safe to surface in history/debugging, never secrets).
  static String? blockedReason({
    required AppAlert alert,
    required NotificationPrefs prefs,
    required DateTime now,
    required int deliveredToday,
    required DateTime? lastDeliveredAt,
    required DateTime? snoozedUntil,
    required bool muted,
  }) {
    if (muted) return 'muted';
    if (!kindEnabled(alert.kind, prefs)) return 'disabled_in_settings';
    if (snoozedUntil != null && now.isBefore(snoozedUntil)) {
      return 'snoozed';
    }
    if (inQuietHours(now, prefs)) return 'quiet_hours';
    if (deliveredToday >= prefs.dailyCap) return 'daily_cap';
    if (lastDeliveredAt != null &&
        now.difference(lastDeliveredAt) < dedupeWindow) {
      return 'duplicate';
    }
    return null;
  }
}
