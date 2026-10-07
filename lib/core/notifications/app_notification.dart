/// Deterministic alert kinds. Every kind maps to a user preference
/// toggle; security/payment lifecycle kinds are always on and live
/// outside this file (see [NotificationPrefs] — no toggle exists for them).
enum AppAlertKind {
  heavySpending,
  budgetWarning,
  runwayRisk,
  goalAtRisk,
  debtAging,
  recurringDue,
  weeklyReview,
  monthEndRisk,
}

/// Severity is display-only; the deterministic evaluation decides
/// presence, never an LLM.
enum AppAlertSeverity { info, warning, critical }

/// A locally-evaluated financial alert. Produced ONLY by
/// [ProactiveAlertEngine] from engine numbers + prefs — the LLM may later
/// explain one, but never creates one.
class AppAlert {
  /// Stable dedupe identity, e.g. `runway_risk`, `goal_<id>`.
  final String key;
  final AppAlertKind kind;
  final AppAlertSeverity severity;
  final String title;
  final String body;

  /// Deep link handled in-app, e.g. `studentpe://goals`.
  /// Never an arbitrary URL — the hub allow-lists known routes.
  final String deepLink;

  const AppAlert({
    required this.key,
    required this.kind,
    required this.severity,
    required this.title,
    required this.body,
    required this.deepLink,
  });
}

/// A delivered (or deliberately skipped) notification record.
class DeliveredNotification {
  final String key;
  final String title;
  final String body;
  final String deepLink;
  final DateTime deliveredAt;
  final bool skipped;
  final String? skipReason;

  const DeliveredNotification({
    required this.key,
    required this.title,
    required this.body,
    required this.deepLink,
    required this.deliveredAt,
    this.skipped = false,
    this.skipReason,
  });

  Map<String, Object?> toJson() => {
        'key': key,
        'title': title,
        'body': body,
        'deepLink': deepLink,
        'deliveredAt': deliveredAt.toIso8601String(),
        'skipped': skipped,
        'skipReason': skipReason,
      };

  static DeliveredNotification? fromJson(Map<String, dynamic> m) {
    try {
      return DeliveredNotification(
        key: m['key'] as String,
        title: (m['title'] as String?) ?? '',
        body: (m['body'] as String?) ?? '',
        deepLink: (m['deepLink'] as String?) ?? '',
        deliveredAt:
            DateTime.tryParse(m['deliveredAt'] as String? ?? '') ??
                DateTime.fromMillisecondsSinceEpoch(0),
        skipped: (m['skipped'] as bool?) ?? false,
        skipReason: m['skipReason'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}
