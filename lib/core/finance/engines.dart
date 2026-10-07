// Pure deterministic finance engines — the single authoritative
// calculation path for Studentpe.
//
// Rules:
// - No Flutter imports, no I/O, no clocks beyond explicit `today`
//   parameters. Every function is a pure function of its inputs, so the
//   same fact produces the same result on Home, Agent, Goals, Activity
//   and in tests.
// - Engines compute; they never fetch. Wiring (repositories, Supabase,
//   FinanceEngine state) lives in agent_tools.dart / finance_engine.dart.
// - Demo fixtures (balances, monthly aggregates) are INPUTS to these
//   functions, never embedded outputs. Two demo personas may legitimately
//   differ in inputs (app: 4250, agent demo: 2460) while sharing every
//   calculation below.

/// Calendar helpers shared by runway/goal math.
abstract final class RunwayEngine {
  /// Whole days of runway consumed by [amount] at [divisor] per day.
  /// [roundUp] true (ceil) answers "days of safe room consumed" for
  /// purchase simulation; false (floor) answers "burn days elapsed" for
  /// payment recording. Non-positive amounts consume nothing; a
  /// non-positive divisor means "cannot compute" → 0 shift claimed.
  static int shiftDays(double amount, double divisor,
      {required bool roundUp}) {
    if (amount <= 0 || divisor <= 0) return 0;
    final q = amount / divisor;
    return roundUp ? q.ceil() : q.floor();
  }

  static DateTime applyShift(DateTime runOut, int days) =>
      runOut.subtract(Duration(days: days));

  /// Date-based day difference (ignores time-of-day so demo fixtures
  /// like "today + 12 days" stay exactly 12).
  static int daysUntil(DateTime from, DateTime to) {
    final a = DateTime(from.year, from.month, from.day);
    final b = DateTime(to.year, to.month, to.day);
    return b.difference(a).inDays;
  }

  /// Projected run-out from current burn. Caps at 366 days when there
  /// is effectively no burn (documented, not silent infinity).
  static ({int daysLeft, DateTime runOut}) project({
    required double balance,
    required double dailyBurn,
    required DateTime today,
  }) {
    if (balance <= 0) {
      return (daysLeft: 0, runOut: today);
    }
    if (dailyBurn <= 0) {
      return (
        daysLeft: 366,
        runOut: DateTime(today.year + 1, today.month, today.day)
      );
    }
    final days = (balance / dailyBurn).floor();
    return (
      daysLeft: days,
      runOut: DateTime(today.year, today.month, today.day)
          .add(Duration(days: days))
    );
  }

  static String monthAbbr(int m) => const [
        '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
      ][m.clamp(1, 12)];

  static String label(DateTime d) => '${d.day} ${monthAbbr(d.month)}';
}

/// Monthly budget breakdown. Committed money is never reported as
/// freely spendable: flexible = balance − fixed − planned − savings.
class BudgetInput {
  final double balance;
  final double fixedCommitments;
  final double plannedAllocations;
  final double savingsCommitment;
  final int remainingDays;
  const BudgetInput({
    required this.balance,
    required this.fixedCommitments,
    required this.plannedAllocations,
    required this.savingsCommitment,
    required this.remainingDays,
  });
}

class BudgetResult {
  final double flexible;
  final double safeDaily;
  final bool overCommitted;
  const BudgetResult({
    required this.flexible,
    required this.safeDaily,
    required this.overCommitted,
  });
}

abstract final class BudgetEngine {
  static BudgetResult plan(BudgetInput i) {
    final flexible =
        i.balance - i.fixedCommitments - i.plannedAllocations - i.savingsCommitment;
    if (i.remainingDays <= 0 || flexible <= 0) {
      return BudgetResult(
        flexible: flexible.clamp(0, 1e12),
        safeDaily: 0,
        overCommitted: flexible < 0,
      );
    }
    return BudgetResult(
      flexible: flexible,
      safeDaily: flexible / i.remainingDays,
      overCommitted: false,
    );
  }
}

/// Minimal dated spend for baseline math (mapped from ActivityTxn so
/// core stays decoupled from feature models).
class DatedSpend {
  final String dayGroup;
  final String category;
  final double amount; // signed: negative = spent
  const DatedSpend(this.dayGroup, this.category, this.amount);
}

class BaselineResult {
  final double totalSpent;
  final double totalReceived;
  final double avgDailySpent;
  final Map<String, double> categorySpent;
  final String? topCategory;

  /// Weekend patterns need weekday-dated history, which the current
  /// timeline does not carry — reported as unsupported, never guessed.
  final String? weekendNote;
  const BaselineResult({
    required this.totalSpent,
    required this.totalReceived,
    required this.avgDailySpent,
    required this.categorySpent,
    required this.topCategory,
    required this.weekendNote,
  });
}

abstract final class BaselineEngine {
  static BaselineResult analyze(List<DatedSpend> spends) {
    var spent = 0.0;
    var received = 0.0;
    final days = <String>{};
    final cats = <String, double>{};
    for (final s in spends) {
      days.add(s.dayGroup);
      if (s.amount < 0) {
        spent += -s.amount;
        cats[s.category] = (cats[s.category] ?? 0) + -s.amount;
      } else {
        received += s.amount;
      }
    }
    String? top;
    var topAmt = 0.0;
    cats.forEach((k, v) {
      if (v > topAmt) {
        topAmt = v;
        top = k;
      }
    });
    return BaselineResult(
      totalSpent: spent,
      totalReceived: received,
      avgDailySpent: days.isEmpty ? 0 : spent / days.length,
      categorySpent: Map.unmodifiable(cats),
      topCategory: top,
      weekendNote: 'Weekend comparison needs weekday-dated history.',
    );
  }
}

enum AlertLevel { normal, elevated, heavy, critical }

class AlertEvaluation {
  final AlertLevel level;
  final double spentToday;
  final double baseline;
  final double ratio;
  const AlertEvaluation({
    required this.level,
    required this.spentToday,
    required this.baseline,
    required this.ratio,
  });

  String get label => const {
        AlertLevel.normal: 'Normal',
        AlertLevel.elevated: 'Elevated',
        AlertLevel.heavy: 'Heavy',
        AlertLevel.critical: 'Critical',
      }[level]!;
}

abstract final class AlertEngine {
  /// Thresholds on spent/baseline ratio. A non-positive baseline means
  /// "no baseline" → any positive spend is at least elevated.
  static AlertEvaluation evaluate(
      {required double spentToday, required double normalDaily}) {
    if (spentToday <= 0) {
      return AlertEvaluation(
          level: AlertLevel.normal,
          spentToday: spentToday,
          baseline: normalDaily,
          ratio: 0);
    }
    if (normalDaily <= 0) {
      return AlertEvaluation(
          level: AlertLevel.elevated,
          spentToday: spentToday,
          baseline: normalDaily,
          ratio: double.infinity);
    }
    final ratio = spentToday / normalDaily;
    final level = ratio >= 3
        ? AlertLevel.critical
        : ratio >= 1.5
            ? AlertLevel.heavy
            : ratio > 1
                ? AlertLevel.elevated
                : AlertLevel.normal;
    return AlertEvaluation(
        level: level,
        spentToday: spentToday,
        baseline: normalDaily,
        ratio: ratio);
  }
}

enum SimVerdict { comfortable, tight, notNow }

class SimulationInput {
  final double balance;
  final double safeDaily;
  final DateTime runOutBefore;
  final double upcomingCommitments;
  final double amount;
  const SimulationInput({
    required this.balance,
    required this.safeDaily,
    required this.runOutBefore,
    required this.upcomingCommitments,
    required this.amount,
  });
}

class SimulationResult {
  final double balanceAfter;
  final double safeAfter;
  final int runwayShiftDays;
  final DateTime runOutAfter;
  final SimVerdict verdict;

  /// Demo goal-impact model (documented simplification): each consumed
  /// safe-day delays the illustrative goal target by one day.
  final int goalDelayDays;
  const SimulationResult({
    required this.balanceAfter,
    required this.safeAfter,
    required this.runwayShiftDays,
    required this.runOutAfter,
    required this.verdict,
    required this.goalDelayDays,
  });
}

abstract final class SimulationEngine {
  static SimulationResult simulate(SimulationInput i) {
    final balanceAfter = (i.balance - i.amount).clamp(0, 1e12).toDouble();
    final safeAfter = (i.safeDaily - i.amount).clamp(0, 1e12).toDouble();
    final shift = RunwayEngine.shiftDays(i.amount, i.safeDaily,
        roundUp: true);
    final verdict = balanceAfter < i.upcomingCommitments
        ? SimVerdict.notNow
        : safeAfter <= 0.01
            ? SimVerdict.tight
            : safeAfter >= 0.5 * i.safeDaily
                ? SimVerdict.comfortable
                : SimVerdict.tight;
    return SimulationResult(
      balanceAfter: balanceAfter,
      safeAfter: safeAfter,
      runwayShiftDays: shift,
      runOutAfter: RunwayEngine.applyShift(i.runOutBefore, shift),
      verdict: verdict,
      goalDelayDays: shift,
    );
  }
}

class GoalProjection {
  final double remaining;
  final int progressPct;
  final int daysToFinish; // -1 when pace is non-positive
  final double requiredDaily; // for a target date; -1 when undated
  final bool feasibleAtPace;
  const GoalProjection({
    required this.remaining,
    required this.progressPct,
    required this.daysToFinish,
    required this.requiredDaily,
    required this.feasibleAtPace,
  });
}

abstract final class GoalEngine {
  static GoalProjection project({
    required double target,
    required double saved,
    required double perDay,
    required double capacityPerDay,
    DateTime? deadline,
    DateTime? today,
  }) {
    final remaining = (target - saved).clamp(0, 1e12).toDouble();
    final progress =
        target <= 0 ? 0 : ((saved / target) * 100).round().clamp(0, 100);
    final days = perDay <= 0 ? -1 : (remaining / perDay).ceil();
    var required = -1.0;
    if (deadline != null) {
      final now = today ?? DateTime.now();
      final daysLeft = RunwayEngine.daysUntil(now, deadline);
      required = daysLeft <= 0 ? remaining : remaining / daysLeft;
    }
    return GoalProjection(
      remaining: remaining,
      progressPct: progress,
      daysToFinish: days,
      requiredDaily: required,
      feasibleAtPace: perDay > 0 && perDay <= capacityPerDay,
    );
  }
}

/// Deterministic money splitting. Remainder rupees go to the earliest
/// participants first — stable, explainable, no LLM math.
abstract final class SplitEngine {
  static List<double> equalShares(double total, int n) {
    if (n <= 0) throw ArgumentError('participants must be > 0');
    if (total < 0) throw ArgumentError('total must be >= 0');
    final base = (total / n).floorToDouble();
    var rest = (total - base * n).round();
    return List.generate(n, (i) {
      if (rest > 0) {
        rest -= 1;
        return base + 1;
      }
      return base;
    });
  }

  static List<double> customShares(double total, List<double> shares) {
    final sum = shares.fold(0.0, (a, b) => a + b);
    if ((sum - total).abs() > 1e-6) {
      throw ArgumentError('shares sum $sum != total $total');
    }
    return List.unmodifiable(shares);
  }

  static List<double> percentShares(
      double total, List<double> percents) {
    final sum = percents.fold(0.0, (a, b) => a + b);
    if ((sum - 100).abs() > 1e-6) {
      throw ArgumentError('percents sum $sum != 100');
    }
    final raw = percents.map((p) => total * p / 100).toList();
    final floored = raw.map((v) => v.floorToDouble()).toList();
    var rest = (total - floored.fold(0.0, (a, b) => a + b)).round();
    var i = 0;
    while (rest > 0) {
      floored[i % floored.length] += 1;
      rest -= 1;
      i += 1;
    }
    return floored;
  }
}

/// Minimal-transfer settlement (greedy min-cash-flow, optimal for the
/// single-debtor/single-creditor cases students hit; near-minimal
/// otherwise). Positive net = should RECEIVE.
class Transfer {
  final String from;
  final String to;
  final double amount;
  const Transfer(this.from, this.to, this.amount);
}

abstract final class SettlementEngine {
  static List<Transfer> simplify(Map<String, double> net) {
    final debtors = net.entries
        .where((e) => e.value < -1e-9)
        .map((e) => MapEntry(e.key, -e.value))
        .toList();
    final creditors = net.entries
        .where((e) => e.value > 1e-9)
        .map((e) => MapEntry(e.key, e.value))
        .toList();
    final out = <Transfer>[];
    var i = 0, j = 0;
    while (i < debtors.length && j < creditors.length) {
      final pay = debtors[i].value < creditors[j].value
          ? debtors[i].value
          : creditors[j].value;
      final amt = (pay * 100).round() / 100;
      out.add(Transfer(debtors[i].key, creditors[j].key, amt));
      debtors[i] = MapEntry(debtors[i].key, debtors[i].value - pay);
      creditors[j] =
          MapEntry(creditors[j].key, creditors[j].value - pay);
      if (debtors[i].value <= 1e-9) i++;
      if (creditors[j].value <= 1e-9) j++;
    }
    return out;
  }
}

/// Transparent wellness scoring (documents the existing 4-factor model):
/// score = round(mean(budget, savings, stability, buffer)), 0–100 each.
/// An awareness indicator, never a credit score.
class WellnessResult {
  final int score;
  final String strongest;
  final String weakest;
  const WellnessResult({
    required this.score,
    required this.strongest,
    required this.weakest,
  });
}

abstract final class WellnessEngine {
  static WellnessResult score({
    required int budget,
    required int savings,
    required int stability,
    required int buffer,
  }) {
    final factors = {
      'Budget': budget.clamp(0, 100),
      'Savings': savings.clamp(0, 100),
      'Stability': stability.clamp(0, 100),
      'Buffer': buffer.clamp(0, 100),
    };
    var strong = 'Budget', weak = 'Budget';
    factors.forEach((k, v) {
      if (v > factors[strong]!) strong = k;
      if (v < factors[weak]!) weak = k;
    });
    final mean =
        factors.values.reduce((a, b) => a + b) / factors.length;
    return WellnessResult(
        score: mean.round(), strongest: strong, weakest: weak);
  }

  static String label(int score) => score >= 80
      ? 'Excellent'
      : score >= 60
          ? 'Good'
          : score >= 40
              ? 'Tight'
              : 'Strained';
}

/// Alert-fatigue policy (pure): caps, quiet hours, snooze and
/// dismissal suppression. No notification plugin involved — the caller
/// decides delivery; this decides eligibility.
abstract final class AlertPolicy {
  static bool shouldNotify({
    required DateTime now,
    required DateTime? lastShown,
    required DateTime? snoozedUntil,
    required int shownToday,
    int dailyCap = 3,
    int quietStartHour = 23,
    int quietEndHour = 7,
    String? currentKey,
    String? lastKey,
  }) {
    if (snoozedUntil != null && now.isBefore(snoozedUntil)) {
      return false;
    }
    final h = now.hour;
    final quiet = quietStartHour <= quietEndHour
        ? (h >= quietStartHour && h < quietEndHour)
        : (h >= quietStartHour || h < quietEndHour);
    if (quiet) return false;
    if (shownToday >= dailyCap) return false;
    if (currentKey != null &&
        lastShown != null &&
        currentKey == lastKey) {
      return false; // same condition already surfaced
    }
    return true;
  }
}
