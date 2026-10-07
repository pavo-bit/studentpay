import '../../features/shared/models.dart';
import 'app_notification.dart';

/// Deterministic financial-alert evaluation. Pure functions of verified
/// engine numbers + prefs + clock — the ONLY thing that decides an alert
/// exists. An LLM may later explain an alert's wording; it can never
/// create, suppress or alter one.
abstract final class ProactiveAlertEngine {
  /// Evaluates every alert rule. Returns the alerts that fire; the
  /// [NotificationHub] still gates each through prefs/quiet/caps.
  static List<AppAlert> evaluate({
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
    required DateTime now,
  }) {
    final out = <AppAlert>[];
    final heavy = normalDaily > 0 && spentToday >= normalDaily * 1.5;
    if (heavy) {
      out.add(AppAlert(
        key: 'heavy_spending',
        kind: AppAlertKind.heavySpending,
        severity: AppAlertSeverity.warning,
        title: 'Heavy spending day',
        body:
            'You have spent ${_inr(spentToday)} today — about ${(spentToday / normalDaily).toStringAsFixed(1)}× your usual ${_inr(normalDaily)}.',
        deepLink: 'studentpe://activity',
      ));
    }

    final daysToRunway = _date(runway).difference(_date(now)).inDays;
    if (daysToRunway <= 3 && balance >= 0) {
      out.add(AppAlert(
        key: 'runway_risk',
        kind: AppAlertKind.runwayRisk,
        severity: AppAlertSeverity.critical,
        title: 'Running out soon',
        body:
            'At your current pace your money runs out around ${_label(runway)}. Consider pausing non-essential spending.',
        deepLink: 'studentpe://home',
      ));
    } else if (daysToRunway <= 7 && balance >= 0) {
      out.add(AppAlert(
        key: 'runway_watch',
        kind: AppAlertKind.runwayRisk,
        severity: AppAlertSeverity.warning,
        title: 'Runway tightening',
        body:
            'About $daysToRunway days of runway left (until ${_label(runway)}).',
        deepLink: 'studentpe://home',
      ));
    }

    if (monthlyIncome > 0 && monthSpent >= monthlyIncome * 0.8) {
      out.add(AppAlert(
        key: 'budget_warning',
        kind: AppAlertKind.budgetWarning,
        severity: AppAlertSeverity.warning,
        title: 'Budget warning',
        body:
            'You have used ${_inr(monthSpent)} of ${_inr(monthlyIncome)} this month.',
        deepLink: 'studentpe://activity',
      ));
    }

    for (final g in goals) {
      final remaining = g.target - g.current;
      if (remaining <= 0) continue;
      final deadline = _parseDate(g.targetDateLabel);
      if (deadline == null) continue; // No date → no fabricated risk.
      final daysLeft = _date(deadline).difference(_date(now)).inDays;
      if (daysLeft < 0 || daysLeft > 365) continue;
      final needDaily = remaining / (daysLeft + 1);
      if (needDaily > safeToday && safeToday >= 0) {
        out.add(AppAlert(
          key: 'goal_${g.id}',
          kind: AppAlertKind.goalAtRisk,
          severity: AppAlertSeverity.warning,
          title: 'Goal at risk: ${g.name}',
          body:
              '${g.name} needs ${_inr(needDaily)}/day to finish on time; your safe-to-spend is ${_inr(safeToday)}/day.',
          deepLink: 'studentpe://goals',
        ));
      }
    }

    final youOwe = debts
        .where((d) => !d.owedToYou)
        .fold<double>(0, (s, d) => s + d.amount);
    final oweCount = debts.where((d) => !d.owedToYou).length;
    if (youOwe > 0) {
      out.add(AppAlert(
        key: 'debt_aging',
        kind: AppAlertKind.debtAging,
        severity: youOwe > safeToday * 7
            ? AppAlertSeverity.critical
            : AppAlertSeverity.warning,
        title: 'Debts outstanding',
        body:
            'You owe ${_inr(youOwe)} across $oweCount ${oweCount == 1 ? 'debt' : 'debts'}. Settling keeps your buffer intact.',
        deepLink: 'studentpe://activity',
      ));
    }

    if (fixedCommitments > 0) {
      final next = _nextAllowance(now, allowanceDay);
      final days = _date(next).difference(_date(now)).inDays;
      if (days <= 3) {
        out.add(AppAlert(
          key: 'recurring_due',
          kind: AppAlertKind.recurringDue,
          severity: AppAlertSeverity.info,
          title: 'Fixed expenses due soon',
          body:
              '${_inr(fixedCommitments)} in commitments lands around ${_label(next)}. Keep it reserved.',
          deepLink: 'studentpe://home',
        ));
      }
    }

    if (now.weekday == DateTime.sunday) {
      out.add(AppAlert(
        key: 'weekly_review',
        kind: AppAlertKind.weeklyReview,
        severity: AppAlertSeverity.info,
        title: 'Weekly money review',
        body:
            'Spent ${_inr(monthSpent)} this month · saved ${_inr(savedThisMonth)}. One minute to review the week.',
        deepLink: 'studentpe://activity',
      ));
    }

    if (balance < fixedCommitments && fixedCommitments > 0) {
      out.add(AppAlert(
        key: 'month_end_risk',
        kind: AppAlertKind.monthEndRisk,
        severity: AppAlertSeverity.critical,
        title: 'Month-end risk',
        body:
            'Your balance (${_inr(balance)}) is below fixed commitments (${_inr(fixedCommitments)}). Protect the essentials first.',
        deepLink: 'studentpe://home',
      ));
    }
    return out;
  }

  // ---------- helpers (pure) ----------

  static DateTime _date(DateTime d) => DateTime(d.year, d.month, d.day);

  static String _inr(double v) => '₹${v.round()}';

  static String _label(DateTime d) =>
      '${d.day} ${RunwayMonth.abbr(d.month)}';

  static DateTime _nextAllowance(DateTime now, int day) {
    final d = day.clamp(1, 28);
    if (now.day < d) return DateTime(now.year, now.month, d);
    final nx = DateTime(now.year, now.month + 1, 1);
    return DateTime(nx.year, nx.month, d);
  }

  static const _months = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
    'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
  };

  /// Best-effort parse of goal deadline labels ('Dec 31, 2025', ISO).
  /// Null when unparseable — callers skip instead of guessing.
  static DateTime? _parseDate(String? label) {
    if (label == null || label.trim().isEmpty) return null;
    final iso = DateTime.tryParse(label.trim());
    if (iso != null) return iso;
    final m = RegExp(
            r'([A-Za-z]{3,9})\s+(\d{1,2}),\s*(\d{4})')
        .firstMatch(label.trim());
    if (m == null) return null;
    final mon = _months[m.group(1)!.toLowerCase().substring(0, 3)];
    if (mon == null) return null;
    try {
      return DateTime(
          int.parse(m.group(3)!), mon, int.parse(m.group(2)!));
    } catch (_) {
      return null;
    }
  }
}

/// Month labels without importing UI/format utilities into the engine.
abstract final class RunwayMonth {
  static String abbr(int m) => const [
        '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
      ][m.clamp(1, 12)];
}
