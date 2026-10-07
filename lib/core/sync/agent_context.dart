import '../finance/engines.dart';
import '../../features/agent/domain/agent_models.dart';
import '../../features/agent/tools/agent_tools.dart';
import '../../features/shared/models.dart';

/// Real-data inputs for [AgentTools.fromBackend], derived from repository
/// rows — never raw database tables. The Agent keeps its boundary:
/// Agent → AgentTools → repositories → backend.
///
/// Derivations are deterministic and documented approximations:
/// - Food delivery = month debit sum in Food.
/// - Small purchases = month debit sum under ₹100.
/// - Weekends cannot be derived: the timeline carries day-groups, not
///   weekdays (see BaselineEngine.weekendNote) — reported honestly.
/// - Group membership names come from display labels only; per-person
///   pending counts are unavailable, so each open debt counts once.
/// - Goal context uses the first goal (primary); the UI orders it first.
class AgentContextData {
  final MonthlyDrivers monthly;
  final List<OwedPerson> owedToYou;
  final List<OwedPerson> youOwe;
  final double goalTarget;
  final double goalSaved;
  final String goalDate;
  final String goalPaceNote;

  const AgentContextData({
    required this.monthly,
    required this.owedToYou,
    required this.youOwe,
    required this.goalTarget,
    required this.goalSaved,
    required this.goalDate,
    required this.goalPaceNote,
  });

  Map<String, dynamic> toCacheJson() => {
        'foodDelivery': monthly.foodDelivery,
        'foodNote': monthly.foodNote,
        'smallPurchases': monthly.smallPurchases,
        'smallNote': monthly.smallNote,
        'weekends': monthly.weekends,
        'weekendNote': monthly.weekendNote,
        'reducibleWeekly': monthly.reducibleWeekly,
        'owedToYou': [
          for (final p in owedToYou)
            {'name': p.name, 'pending': p.pendingCount, 'amount': p.amount},
        ],
        'youOwe': [
          for (final p in youOwe)
            {'name': p.name, 'pending': p.pendingCount, 'amount': p.amount},
        ],
        'goalTarget': goalTarget,
        'goalSaved': goalSaved,
        'goalDate': goalDate,
        'goalPaceNote': goalPaceNote,
      };

  static AgentContextData? fromCacheJson(Map<String, dynamic>? m) {
    if (m == null) return null;
    try {
      List<OwedPerson> people(Object? raw) {
        if (raw is! List) return const [];
        final out = <OwedPerson>[];
        for (final e in raw) {
          if (e is Map<String, dynamic>) {
            out.add(OwedPerson(
              (e['name'] as String?) ?? '?',
              (e['pending'] as num?)?.toInt() ?? 1,
              ((e['amount'] as num?) ?? 0).toDouble(),
            ));
          }
        }
        return out;
      }

      return AgentContextData(
        monthly: MonthlyDrivers(
          foodDelivery: ((m['foodDelivery'] as num?) ?? 0).toDouble(),
          foodNote: (m['foodNote'] as String?) ?? '',
          smallPurchases: ((m['smallPurchases'] as num?) ?? 0).toDouble(),
          smallNote: (m['smallNote'] as String?) ?? '',
          weekends: ((m['weekends'] as num?) ?? 0).toDouble(),
          weekendNote: (m['weekendNote'] as String?) ?? '',
          reducibleWeekly: ((m['reducibleWeekly'] as num?) ?? 0).toDouble(),
        ),
        owedToYou: people(m['owedToYou']),
        youOwe: people(m['youOwe']),
        goalTarget: ((m['goalTarget'] as num?) ?? 0).toDouble(),
        goalSaved: ((m['goalSaved'] as num?) ?? 0).toDouble(),
        goalDate: (m['goalDate'] as String?) ?? 'No date set',
        goalPaceNote: (m['goalPaceNote'] as String?) ?? '',
      );
    } catch (_) {
      return null;
    }
  }
}

abstract final class AgentContextBuilder {
  /// Builds agent inputs from authoritative repository data.
  /// [safeToday] sizes goal feasibility against real spending room.
  static AgentContextData build({
    required List<ActivityTxn> timeline,
    required List<Goal> goals,
    required List<SplitExpense> splits,
    required List<DebtEntry> debts,
    required double safeToday,
  }) {
    var food = 0.0;
    var small = 0.0;
    var spent = 0.0;
    for (final t in timeline) {
      if (t.isCredit) continue;
      final abs = t.amount.abs();
      spent += abs;
      if (t.category == 'Food') food += abs;
      if (abs < 100) small += abs;
    }
    final monthly = MonthlyDrivers(
      foodDelivery: food,
      foodNote: food <= 0
          ? 'No delivery spend this period'
          : '${(food / (spent <= 0 ? 1 : spent) * 100).round()}% of month spend',
      smallPurchases: small,
      smallNote: small <= 0
          ? 'No small purchases this period'
          : 'Many transactions under ₹100',
      weekends: 0,
      weekendNote: 'Weekend comparison needs weekday-dated history.',
      // Documented simplification: 20% of food spend is the weekly lever.
      reducibleWeekly: (food * 0.2 / 4).clamp(0, 1e9).toDouble(),
    );

    final owedToYou = <OwedPerson>[];
    final youOwe = <OwedPerson>[];
    for (final d in debts) {
      final person = OwedPerson(d.person, 1, d.amount);
      if (d.owedToYou) {
        owedToYou.add(person);
      } else {
        youOwe.add(person);
      }
    }
    // Include unsettled split participants missing from debts so group
    // exposure is never silently dropped.
    final known = {
      for (final p in [...owedToYou, ...youOwe]) p.name,
    };
    for (final s in splits) {
      for (final p in s.participants) {
        if (p.name == 'You' || p.settled || known.contains(p.name)) continue;
        known.add(p.name);
        youOwe.add(OwedPerson(p.name, 1, p.share));
      }
    }

    final Goal? primary = goals.isEmpty ? null : goals.first;
    final target = primary?.target ?? 0;
    final saved = primary?.current ?? 0;
    final projection = GoalEngine.project(
      target: target,
      saved: saved,
      perDay: 50,
      capacityPerDay: safeToday <= 0 ? 0 : safeToday,
      today: DateTime.now(),
    );
    return AgentContextData(
      monthly: monthly,
      owedToYou: List.unmodifiable(owedToYou),
      youOwe: List.unmodifiable(youOwe),
      goalTarget: target,
      goalSaved: saved,
      goalDate: primary?.targetDateLabel ?? 'No date set',
      goalPaceNote: goals.isEmpty
          ? 'No goals yet.'
          : projection.feasibleAtPace
              ? "You're on track."
              : 'Needs a different pace.',
    );
  }
}
