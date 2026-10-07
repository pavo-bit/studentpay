import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/features/activity/presentation/activity_filter.dart';

void main() {
  group('FinanceEngine (single source of truth)', () {
    test('seeds from mock snapshot values', () {
      final e = FinanceEngine.fromMocks();
      expect(e.balance, 4250);
      expect(e.safeToday, 233);
      expect(e.mood, 'Heavy'); // 850 spent vs 340 normal
    });

    test('payment updates balance, safe, runway and ledger', () {
      final e = FinanceEngine.fromMocks();
      final before = e.runway;
      final txn = e.recordPayment(
          merchant: 'Campus Canteen', amount: 450);
      expect(e.balance, 3800);
      expect(e.safeToday, 0); // 233 - 450 clamped
      expect(e.monthSpent, 7750 + 450);
      expect(e.freshTxns.first, txn);
      expect(txn.balanceAfter, 3800);
      expect(e.runway.isBefore(before), isTrue);
    });

    test('preview is pure (no mutation)', () {
      final e = FinanceEngine.fromMocks();
      final pv = e.preview(100);
      expect(pv.afterBalance, 4150);
      expect(pv.afterSafe, 133);
      expect(e.balance, 4250); // untouched
    });

    test('top-up and goal contribution move the right dials', () {
      final e = FinanceEngine.fromMocks();
      e.recordTopUp(amount: 1000, source: 'Allowance');
      expect(e.balance, 5250);
      expect(e.monthReceived, 13000);
      e.recordGoalContribution(amount: 500);
      expect(e.balance, 4750);
      expect(e.savedThisMonth, 500);
    });

    test('mood follows financial state, never color-alone', () {
      final e = FinanceEngine.fromMocks();
      expect(e.moodMessage, isNotEmpty);
      e.recordTopUp(amount: 50000, source: 'Allowance');
      e.spentToday = 10;
      expect(e.mood, 'Stable');
    });

    test('settlement syncs balance for payer', () {
      final e = FinanceEngine.fromMocks();
      e.recordSettlement(amount: 230, youPay: true);
      expect(e.balance, 4250 - 230);
    });
  });

  group('ActivityFilter', () {
    test('inactive by default, active when constrained', () {
      expect(const ActivityFilter().isActive, isFalse);
      expect(
          const ActivityFilter(date: DatePreset.week).isActive,
          isTrue);
      expect(
          const ActivityFilter(
              categories: {'Food'}).isActive,
          isTrue);
      expect(
          const ActivityFilter(moneyInOnly: true).isActive,
          isTrue);
    });
  });
}
