import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/app/app.dart';
import 'package:student_pay/features/activity/presentation/pages/activity_page.dart';
import 'package:student_pay/features/goals/presentation/pages/goals_page.dart';
import 'package:student_pay/features/goals/presentation/goals_controller.dart';
import 'package:student_pay/features/shared/repositories.dart';

void main() {
  testWidgets('Studentpe boots to Welcome', (tester) async {
    await tester.pumpWidget(const StudentPayApp());
    await tester.pumpAndSettle();
    expect(find.text('Studentpe'), findsWidgets);
    expect(find.text('Get Started'), findsOneWidget);
  });

  testWidgets('Activity page shows header and tabs', (tester) async {
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: ActivityPage())));
    await tester.pumpAndSettle();
    expect(find.text('Activity'), findsWidgets);
    expect(find.text('Transactions'), findsOneWidget);
    expect(find.text('Splits'), findsOneWidget);
    expect(find.text('Debts'), findsOneWidget);
    // Default transactions tab content from mock timeline.
    expect(find.text('Campus Canteen'), findsWidgets);
  });

  testWidgets('Goals page shows featured goal and list', (tester) async {
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: GoalsPage())));
    await tester.pumpAndSettle();
    expect(find.text('Goals'), findsWidgets);
    expect(find.text('Laptop'), findsWidgets);
    expect(find.text('All Goals'), findsOneWidget);
    expect(find.text('New Goal'), findsOneWidget);
  });

  group('Activity mock repositories', () {
    test('timeline has Today + Yesterday groups and month total', () {
      const repo = MockTransactionRepository();
      final timeline = repo.timeline();
      expect(timeline.length, 7);
      expect(timeline.where((t) => t.dayGroup == 'Today').length, 4);
      expect(timeline.where((t) => t.dayGroup == 'Yesterday').length, 3);
      expect(repo.monthSpent(), 7750);
    });

    test('splits and debts match spec totals', () {
      const splits = MockSplitRepository();
      const debts = MockDebtRepository();
      final dinner =
          splits.all().firstWhere((s) => s.title == 'Dinner with Friends');
      expect(dinner.total, 1200);
      expect(dinner.yourShare, 300);
      expect(dinner.toSettle, 900);
      expect(debts.owedToYou(), 850);
      expect(debts.youOwe(), 320);
    });
  });

  group('Goals logic', () {
    test('mock goals match spec values', () {
      const repo = MockGoalRepository();
      final goals = repo.all();
      final laptop = goals.firstWhere((g) => g.name == 'Laptop');
      expect(laptop.current, 8000);
      expect(laptop.target, 30000);
      expect(laptop.progressPct, 27);
    });

    test('addSavings updates balance without exceeding target', () {
      final ctrl = GoalsController();
      ctrl.addSavings('g1', 500);
      final laptop = ctrl.goals.firstWhere((g) => g.id == 'g1');
      expect(laptop.current, 8500);
      expect(laptop.remaining, 21500);
    });

    test('simulation math is deterministic', () {
      expect(GoalSimulationService.daysToFinish(22000, 50), 440);
      expect(GoalSimulationService.daysToFinish(22000, 100), 220);
      expect(GoalSimulationService.daysToFinish(22000, 0), -1);
    });
  });
}
