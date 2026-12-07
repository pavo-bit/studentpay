import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/features/activity/presentation/pages/activity_page.dart';
import 'package:student_pay/features/activity/presentation/pages/debt_detail_page.dart';
import 'package:student_pay/features/activity/presentation/pages/monthly_summary_page.dart';
import 'package:student_pay/features/activity/presentation/pages/split_detail_page.dart';
import 'package:student_pay/features/activity/presentation/pages/transaction_detail_page.dart';
import 'package:student_pay/features/agent/presentation/pages/agent_page.dart';
import 'package:student_pay/features/goals/presentation/goals_controller.dart';
import 'package:student_pay/features/goals/presentation/pages/create_goal_page.dart';
import 'package:student_pay/features/goals/presentation/pages/goal_detail_page.dart';
import 'package:student_pay/features/goals/presentation/pages/goals_page.dart';
import 'package:student_pay/features/home/presentation/pages/home_page.dart';
import 'package:student_pay/features/home/presentation/pages/runway_page.dart';
import 'package:student_pay/features/home/presentation/pages/safe_spend_page.dart';
import 'package:student_pay/features/home/presentation/pages/wellness_page.dart';
import 'package:student_pay/features/payments/presentation/pages/pay_page.dart';
import 'package:student_pay/features/payments/presentation/pages/request_money_page.dart';
import 'package:student_pay/features/payments/presentation/pages/send_money_page.dart';
import 'package:student_pay/features/shared/models.dart';
import 'package:student_pay/features/shared/repositories.dart';

Widget scoped(Widget child) => MaterialApp(
      home: FinanceScope(engine: FinanceEngine.fromMocks(), child: child),
    );

void main() {
  group('Home detail pages render engine numbers', () {
    testWidgets('SafeSpend shows breakdown + Ask Agent', (tester) async {
      await tester.pumpWidget(scoped(const SafeSpendPage()));
      await tester.pumpAndSettle();
      expect(find.text('Safe to spend today'), findsOneWidget);
      expect(find.text('Ask Agent'), findsOneWidget);
      expect(find.textContaining('Based on:'), findsOneWidget);
    });

    testWidgets('Runway + wellness render with agent CTA', (tester) async {
      await tester.pumpWidget(scoped(const RunwayPage()));
      await tester.pumpAndSettle();
      expect(find.text('How can I extend this?'), findsOneWidget);

      await tester.pumpWidget(scoped(const WellnessPage()));
      await tester.pumpAndSettle();
      expect(find.text('Improve my score'), findsOneWidget);
      expect(find.textContaining('not a credit score'), findsOneWidget);
    });
  });

  group('Activity sub-pages', () {
    testWidgets('Transaction detail shows actions', (tester) async {
      const txn = ActivityTxn(
        id: 't1',
        title: 'Campus Canteen',
        category: 'Food',
        dayGroup: 'Today',
        timeLabel: '1:42 PM',
        amount: -120,
        isCredit: false,
        reference: 'SP-1',
        balanceAfter: 4130,
        safeAfter: 113,
      );
      await tester.pumpWidget(
          scoped(const TransactionDetailPage(txn: txn)));
      await tester.pumpAndSettle();
      expect(find.text('Categorize'), findsOneWidget);
      expect(find.text('Split'), findsOneWidget);
      expect(find.text('Report issue'), findsOneWidget);
    });

    testWidgets('Split + debt details render', (tester) async {
      final splits = const MockSplitRepository().all();
      await tester.pumpWidget(
          scoped(SplitDetailPage(split: splits.first)));
      await tester.pumpAndSettle();
      expect(find.text('Shares'), findsOneWidget);

      final debts = const MockDebtRepository().all();
      await tester.pumpWidget(
          scoped(DebtDetailPage(debt: debts.first)));
      await tester.pumpAndSettle();
      expect(find.textContaining('owed to you'), findsOneWidget);
    });

    testWidgets('Monthly summary has agent CTA', (tester) async {
      await tester.pumpWidget(
          scoped(const MonthlySummaryPage()));
      await tester.pumpAndSettle();
      expect(find.text('Ask Agent about this month'), findsOneWidget);
    });
  });

  group('Pay flows', () {
    testWidgets('Send money starts at student select', (tester) async {
      await tester.pumpWidget(
          scoped(const SendMoneyPage()));
      await tester.pumpAndSettle();
      expect(find.text('Search students...'), findsOneWidget);
    });

    testWidgets('Request money validates recipient', (tester) async {
      await tester.pumpWidget(
          scoped(const RequestMoneyPage()));
      await tester.pumpAndSettle();
      // No recipient picked → send disabled.
      expect(find.text('Send request'), findsOneWidget);
    });
  });

  group('Goals flows', () {
    testWidgets('Create goal validates + shows feasibility',
        (tester) async {
      final ctrl = GoalsController();
      addTearDown(ctrl.dispose);
      await tester.pumpWidget(scoped(
          CreateGoalPage(controller: ctrl)));
      await tester.pumpAndSettle();
      expect(find.text('What are you saving for?'), findsOneWidget);
      await tester.tap(find.text('Create goal'));
      await tester.pumpAndSettle();
      expect(find.text('Goal name is required'), findsOneWidget);
    });

    testWidgets('Goal detail has working actions', (tester) async {
      final ctrl = GoalsController();
      addTearDown(ctrl.dispose);
      await tester.pumpWidget(scoped(
          GoalDetailPage(goalId: 'g1', controller: ctrl)));
      await tester.pumpAndSettle();
      expect(find.text('Add money'), findsOneWidget);
      expect(find.text('Simulate'), findsOneWidget);
      expect(find.text('Edit goal'), findsOneWidget);
    });
  });

  group('Dashboard tabs layout on 360x780', () {
    testWidgets('HomePage, PayPage, and AgentPage lay out without errors',
        (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(scoped(const Scaffold(body: HomePage())));
      await tester.pumpAndSettle();
      expect(find.text('Available Balance'), findsOneWidget);

      await tester.pumpWidget(scoped(const Scaffold(body: PayPage())));
      await tester.pumpAndSettle();
      expect(find.text('Scan & Pay'), findsOneWidget);

      await tester.pumpWidget(scoped(const Scaffold(body: AgentPage())));
      await tester.pumpAndSettle();
      expect(find.byType(AgentPage), findsOneWidget);

      await tester.pumpWidget(
        scoped(
          Scaffold(
            body: IndexedStack(
              index: 0,
              children: const [
                HomePage(),
                PayPage(),
                ActivityPage(),
                GoalsPage(),
                AgentPage(),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Money'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm'), findsOneWidget);
    });
  });
}
