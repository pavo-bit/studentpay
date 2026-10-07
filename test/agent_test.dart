import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/features/agent/data/agent_repository.dart';
import 'package:student_pay/features/agent/domain/agent_models.dart';
import 'package:student_pay/features/agent/presentation/agent_controller.dart';
import 'package:student_pay/features/agent/presentation/pages/agent_page.dart';

void main() {
  group('AgentRouter', () {
    test('scenario 1: afford shoes routes with amount + item', () {
      final r = AgentRouter.route('Can I buy these shoes for ₹1,500?');
      expect(r.intent, AgentIntent.afford);
      expect(r.args['amount'], '1500');
      expect(r.args['item'], 'Shoes');
    });

    test('scenario 2: safe-today phrasings', () {
      for (final q in [
        'How much can I spend today?',
        'What is my safe to spend?',
      ]) {
        expect(AgentRouter.route(q).intent, AgentIntent.safeToday);
      }
    });

    test('scenario 3: run-out diagnostic', () {
      expect(AgentRouter.route('Why am I running out of money?').intent,
          AgentIntent.whyRunningOut);
    });

    test('scenario 4: goal status', () {
      expect(AgentRouter.route('How is my phone goal going?').intent,
          AgentIntent.goalStatus);
    });

    test('scenario 5: group balances', () {
      expect(AgentRouter.route('Who owes me money?').intent,
          AgentIntent.groupBalances);
    });

    test('scenario 6: Hinglish expense log', () {
      final r = AgentRouter.route(
          'Kal raat 120 biryani Rahul aur Amit ke saath equal split');
      expect(r.intent,
          anyOf([AgentIntent.logExpense, AgentIntent.splitExpense]));
      expect(r.args['amount'], '120');
    });

    test('scenario 8: ambiguous input asks, never guesses', () {
      final r = AgentRouter.route('Can I buy something nice?');
      expect(r.intent, AgentIntent.unknown);
      expect(r.args['hint'], 'afford');
    });
  });

  group('MockAgentRepository', () {
    test('afford math comes from engine, verdict tight', () async {
      final repo = MockAgentRepository();
      final r = await repo.respond(
          AgentIntent.afford, {'amount': '1500', 'item': 'Shoes'});
      final s = r.simulation!;
      expect(s.price, 1500);
      expect(s.balanceAfter, 960);
      expect(s.safeAfter, 0);
      expect(s.runOutAfter, '12 Oct');
      expect(s.verdict, 'Tight');
      expect(r.actions.map((a) => a.type),
          containsAll(['wait_until_allowance', 'continue_purchase']));
      expect(r.usedTools,
          containsAll(['get_safe_budget', 'simulate_purchase']));
    });

    test('draft splits total deterministically', () async {
      final repo = MockAgentRepository();
      final r = await repo.respond(
          AgentIntent.logExpense, {'amount': '120'});
      final d = r.draft!;
      expect(d.total, 120);
      expect(d.yourShare, 40);
      expect(d.owesYou.values.reduce((a, b) => a + b),
          d.total - d.yourShare);
    });

    test('failOnce drives the error path', () async {
      final repo = MockAgentRepository()..failOnce();
      expect(() => repo.respond(AgentIntent.safeToday, const {}),
          throwsException);
    });
  });

  group('AgentController', () {
    test('full pipeline ends in success with tool trace', () async {
      final c = AgentController();
      await c.send('Can I buy these shoes for ₹1,500?');
      expect(c.pipeline, AgentProcessingState.success);
      expect(c.messages.length, 2);
      final agent = c.messages.last;
      expect(agent.completedTools, isNotEmpty);
      expect(agent.response?.type,
          AgentResponseType.purchaseSimulation);
      expect(c.inputLocked, isFalse);
    });

    test('scenario 9: failure keeps user text and shows safe copy',
        () async {
      final repo = MockAgentRepository()..failOnce();
      final c = AgentController(repo: repo);
      await c.send('How much can I spend today?');
      expect(c.pipeline, AgentProcessingState.error);
      expect(c.messages.first.text,
          'How much can I spend today?'); // text preserved
      final err = c.messages.last.response!;
      expect(err.type, AgentResponseType.error);
      expect(err.text, isNot(contains('Exception')));
      await c.retryLast();
      expect(c.pipeline, AgentProcessingState.success);
    });

    test('scenario 7: offline answers from saved data', () async {
      final c = AgentController();
      c.setOffline(true);
      await c.send('How much can I spend today?');
      expect(c.pipeline, AgentProcessingState.offlineFallback);
      final r = c.messages.last.response!;
      expect(r.type, AgentResponseType.offlineFallback);
      expect(r.text, contains('₹233'));
    });

    test('write actions need confirmation: save appends receipt',
        () async {
      final c = AgentController();
      await c.send('Kal raat 120 biryani Rahul aur Amit ke saath');
      final draftMsg = c.messages.last;
      expect(draftMsg.response?.type,
          AgentResponseType.expenseDraft);
      // Nothing persisted yet — only after confirmSaveExpense.
      await c.confirmSaveExpense(draftMsg.response!.draft!);
      expect(
          c.messages.last.response?.headline, contains('saved'));
    });

    test('reviseDraft recomputes shares', () {
      final c = AgentController();
      final repo = MockAgentRepository();
      return repo
          .respond(AgentIntent.logExpense, {'amount': '120'}).then(
              (r) {
        c.reviseDraft(r.draft!, 150);
        final revised = c.messages.last.response!;
        expect(revised.draft!.total, 150);
        expect(revised.draft!.yourShare, 50);
      });
    });
  });

  group('AgentPage widget', () {
    testWidgets('home renders snapshot, actions, insight',
        (tester) async {
      await tester.pumpWidget(
          const MaterialApp(home: AgentPage()));
      expect(find.text('Studentpe Agent'), findsOneWidget);
      expect(find.text('Can I afford something?'), findsOneWidget);
      expect(find.text('What do you want to know?'),
          findsOneWidget);
      expect(find.text('Recent insight'), findsOneWidget);
    });

    testWidgets('scenario 1 end-to-end: simulation card + why-this',
        (tester) async {
      await tester.pumpWidget(
          const MaterialApp(home: AgentPage()));
      await tester.tap(find.text('Can I afford something?'));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(find.textContaining('Verdict: Tight'), findsOneWidget);
      final why = find.text('Why this? →').first;
      await tester.ensureVisible(why);
      await tester.pumpAndSettle();
      await tester.tap(why);
      await tester.pumpAndSettle();
      expect(find.text('Why this answer?'), findsOneWidget);
      expect(find.text('get_safe_budget'), findsOneWidget);
      expect(find.textContaining('did not calculate'),
          findsOneWidget);
    });

    testWidgets('run-out diagnostic renders drivers', (tester) async {
      await tester.pumpWidget(
          const MaterialApp(home: AgentPage()));
      final tile = find.text('Why am I running out?');
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(find.textContaining('Food delivery'), findsOneWidget);
    });
  });
}
