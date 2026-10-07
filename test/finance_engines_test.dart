import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/core/finance/engines.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/features/agent/data/agent_repository.dart';
import 'package:student_pay/features/agent/domain/agent_models.dart';
import 'package:student_pay/features/agent/tools/agent_tools.dart';

void main() {
  group('BudgetEngine', () {
    test('splits fixed/planned/savings/flexible, never hides commitment',
        () {
      final r = BudgetEngine.plan(const BudgetInput(
        balance: 10000,
        fixedCommitments: 4000,
        plannedAllocations: 2000,
        savingsCommitment: 1000,
        remainingDays: 15,
      ));
      expect(r.flexible, 3000);
      expect(r.safeDaily, 200);
      expect(r.overCommitted, isFalse);
    });

    test('over-commitment is flagged, safe daily floors at zero', () {
      final r = BudgetEngine.plan(const BudgetInput(
        balance: 2000,
        fixedCommitments: 4000,
        plannedAllocations: 0,
        savingsCommitment: 1000,
        remainingDays: 10,
      ));
      expect(r.overCommitted, isTrue);
      expect(r.safeDaily, 0);
    });
  });

  group('RunwayEngine', () {
    test('burn-basis floor shift matches legacy payment behavior', () {
      // floor(1500/340) = 4 — identical to the old inline formula.
      expect(RunwayEngine.shiftDays(1500, 340, roundUp: false), 4);
      expect(RunwayEngine.shiftDays(120, 340, roundUp: false), 0);
      expect(RunwayEngine.shiftDays(0, 340, roundUp: false), 0);
      expect(RunwayEngine.shiftDays(1500, 0, roundUp: false), 0);
    });

    test('safe-basis ceil shift drives simulation dates', () {
      // ceil(1500/233) = 7 → Oct 19 minus 7 = Oct 12 (demo fixture).
      expect(RunwayEngine.shiftDays(1500, 233, roundUp: true), 7);
      final out = RunwayEngine.applyShift(DateTime(2026, 10, 19), 7);
      expect(RunwayEngine.label(out), '12 Oct');
    });

    test('date-based daysUntil is time-of-day proof', () {
      final now = DateTime.now();
      expect(RunwayEngine.daysUntil(now, now.add(const Duration(days: 12))), 12);
    });
  });

  group('BaselineEngine', () {
    test('aggregates spend, never invents weekend patterns', () {
      final r = BaselineEngine.analyze(const [
        DatedSpend('Today', 'Food', -120),
        DatedSpend('Today', 'Food', -480),
        DatedSpend('Today', 'Received', 300),
        DatedSpend('Yesterday', 'Transport', -40),
      ]);
      expect(r.totalSpent, 640);
      expect(r.totalReceived, 300);
      expect(r.avgDailySpent, 320);
      expect(r.topCategory, 'Food');
      expect(r.weekendNote, isNotNull);
    });
  });

  group('AlertEngine (scenario 4 evidence)', () {
    test('850 vs 340 baseline is Heavy at exactly 2.5x', () {
      final e = AlertEngine.evaluate(spentToday: 850, normalDaily: 340);
      expect(e.level, AlertLevel.heavy);
      expect(e.ratio, closeTo(2.5, 1e-9));
      expect(e.label, 'Heavy');
    });

    test('threshold ladder', () {
      expect(AlertEngine.evaluate(spentToday: 0, normalDaily: 340).level,
          AlertLevel.normal);
      expect(AlertEngine.evaluate(spentToday: 340, normalDaily: 340).level,
          AlertLevel.normal);
      expect(AlertEngine.evaluate(spentToday: 400, normalDaily: 340).level,
          AlertLevel.elevated);
      expect(AlertEngine.evaluate(spentToday: 1020, normalDaily: 340).level,
          AlertLevel.critical);
    });
  });

  group('SimulationEngine (scenario 3)', () {
    SimulationInput demo(double amount) => SimulationInput(
          balance: 2460,
          safeDaily: 233,
          runOutBefore: DateTime(2026, 10, 19),
          upcomingCommitments: 800,
          amount: amount,
        );

    test('demo flagship: 1500 → 960/0/Oct12/TIGHT/7-day delay', () {
      final r = SimulationEngine.simulate(demo(1500));
      expect(r.balanceAfter, 960);
      expect(r.safeAfter, 0);
      expect(RunwayEngine.label(r.runOutAfter), '12 Oct');
      expect(r.verdict, SimVerdict.tight);
      expect(r.goalDelayDays, 7);
    });

    test('small purchase stays comfortable', () {
      final r = SimulationEngine.simulate(demo(50));
      expect(r.verdict, SimVerdict.comfortable);
    });

    test('unpayable commitments → NOT_NOW, never silent', () {
      final r = SimulationEngine.simulate(demo(2000));
      expect(r.balanceAfter, 460);
      expect(r.verdict, SimVerdict.notNow);
    });
  });

  group('GoalEngine (scenario 7)', () {
    test('5000-by-December feasibility from pace vs capacity', () {
      final p = GoalEngine.project(
        target: 5000,
        saved: 1000,
        perDay: 50,
        capacityPerDay: 233,
        deadline: DateTime(2026, 12, 31),
        today: DateTime(2026, 10, 6),
      );
      expect(p.remaining, 4000);
      expect(p.daysToFinish, 80);
      expect(p.requiredDaily, closeTo(4000 / 86, 1e-9));
      expect(p.feasibleAtPace, isTrue);
    });

    test('infeasible pace is reported, not hidden', () {
      final p = GoalEngine.project(
        target: 30000,
        saved: 8000,
        perDay: 500,
        capacityPerDay: 233,
        today: DateTime(2026, 10, 6),
      );
      expect(p.feasibleAtPace, isFalse);
    });

    test('what-if: extra 500/month shortens the runway to goal', () {
      const extra = 500 / 30;
      final base = GoalEngine.project(
          target: 15000, saved: 10200, perDay: 50, capacityPerDay: 233);
      final boosted = GoalEngine.project(
          target: 15000,
          saved: 10200,
          perDay: 50 + extra,
          capacityPerDay: 233);
      expect(boosted.daysToFinish, lessThan(base.daysToFinish));
    });
  });

  group('SplitEngine (scenario 6 math)', () {
    test('equal shares with remainder to earliest first', () {
      expect(SplitEngine.equalShares(120, 3), [40, 40, 40]);
      expect(SplitEngine.equalShares(100, 3), [34, 33, 33]);
      expect(SplitEngine.equalShares(150, 3), [50, 50, 50]);
    });

    test('custom and percent splits validate totals', () {
      expect(SplitEngine.customShares(120, [40, 40, 40]), [40, 40, 40]);
      expect(() => SplitEngine.customShares(120, [40, 40]),
          throwsArgumentError);
      expect(SplitEngine.percentShares(200, [50, 25, 25]), [100, 50, 50]);
      expect(() => SplitEngine.percentShares(200, [50, 25]),
          throwsArgumentError);
    });
  });

  group('SettlementEngine', () {
    test('A→B→C chain collapses to minimal transfers', () {
      // A owes B 500, B owes C 300, C owes A 100 →
      // net: A -400, B +200, C +200.
      final out = SettlementEngine.simplify(
          {'A': -400, 'B': 200, 'C': 200});
      expect(out.length, 2);
      final paid = out.fold(0.0, (s, t) => s + t.amount);
      expect(paid, 400);
      expect(out.every((t) => t.from == 'A'), isTrue);
    });

    test('settled ledgers produce nothing', () {
      expect(SettlementEngine.simplify({'A': 0, 'B': 0}), isEmpty);
    });
  });

  group('WellnessEngine (documented 4-factor model)', () {
    test('score is the rounded mean with strongest/weakest named', () {
      final w = WellnessEngine.score(
          budget: 82, savings: 71, stability: 73, buffer: 76);
      expect(w.score, 76);
      expect(w.strongest, 'Budget');
      expect(w.weakest, 'Savings');
      expect(WellnessEngine.label(78), 'Good');
    });
  });

  group('AlertPolicy (fatigue)', () {
    test('caps, quiet hours, snooze and repeats suppress', () {
      final day = DateTime(2026, 10, 6, 14);
      expect(
          AlertPolicy.shouldNotify(
              now: day, lastShown: null, snoozedUntil: null, shownToday: 0),
          isTrue);
      expect(
          AlertPolicy.shouldNotify(
              now: day, lastShown: null, snoozedUntil: null, shownToday: 3),
          isFalse);
      expect(
          AlertPolicy.shouldNotify(
              now: DateTime(2026, 10, 6, 23, 30),
              lastShown: null,
              snoozedUntil: null,
              shownToday: 0),
          isFalse);
      expect(
          AlertPolicy.shouldNotify(
              now: day,
              lastShown: day.subtract(const Duration(hours: 1)),
              snoozedUntil: day.add(const Duration(hours: 1)),
              shownToday: 0),
          isFalse);
      expect(
          AlertPolicy.shouldNotify(
              now: day,
              lastShown: day.subtract(const Duration(hours: 1)),
              snoozedUntil: null,
              shownToday: 1,
              currentKey: 'heavy:850',
              lastKey: 'heavy:850'),
          isFalse);
    });
  });

  group('Single authoritative path (Test E)', () {
    test('mock persona and live-engine repo produce identical figures',
        () async {
      final mock = MockAgentRepository();
      final live = EngineAgentRepository(AgentTools.demo());
      for (final intent in [
        AgentIntent.afford,
        AgentIntent.safeToday,
        AgentIntent.whyRunningOut,
        AgentIntent.goalStatus,
        AgentIntent.groupBalances,
      ]) {
        final args = intent == AgentIntent.afford
            ? {'amount': '1500', 'item': 'Shoes'}
            : const <String, String>{};
        final a = await mock.respond(intent, args);
        final b = await live.respond(intent, args);
        expect(b.headline, a.headline, reason: intent.name);
        expect(b.text, a.text, reason: intent.name);
        expect(b.simulation?.balanceAfter, a.simulation?.balanceAfter);
        expect(b.simulation?.safeAfter, a.simulation?.safeAfter);
        expect(b.simulation?.runOutAfter, a.simulation?.runOutAfter);
      }
    });

    test('agent payload equals direct engine computation', () async {
      final tools = AgentTools.demo();
      final repo = MockAgentRepository(tools: tools);
      final r = await repo.respond(
          AgentIntent.afford, {'amount': '1500', 'item': 'Shoes'});
      final direct = SimulationEngine.simulate(SimulationInput(
        balance: tools.engine.balance,
        safeDaily: tools.engine.safeToday,
        runOutBefore: tools.engine.runway,
        upcomingCommitments: 800,
        amount: 1500,
      ));
      expect(r.simulation!.balanceAfter, direct.balanceAfter);
      expect(r.simulation!.safeAfter, direct.safeAfter);
      expect(r.simulation!.runOutAfter,
          RunwayEngine.label(direct.runOutAfter));
      expect(r.simulation!.goalDelayDays, direct.goalDelayDays);
    });

    test('scenario 5 closed loop: payment → recalculation (live engine)',
        () async {
      final engine = FinanceEngine.fromMocks()
        ..balance = 2460
        ..safeToday = 233
        ..spentToday = 85;
      final tools = AgentTools.live(engine: engine);
      final before = tools.getSafeBudget();
      expect(before.remaining, 148);
      engine.recordPayment(merchant: 'Campus Canteen', amount: 120);
      final after = tools.getSafeBudget();
      // Same engine mutation the Pay flow uses; agent reads new truth.
      expect(after.safeDaily, 113);
      expect(tools.getSnapshot().spentToday, 205);
      final sim = tools.simulatePurchase(amount: 1500);
      expect(sim.balanceAfter, 2340 - 1500);
    });
  });
}
