import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/features/agent/data/agent_repository.dart';
import 'package:student_pay/features/agent/data/llm_agent_repository.dart';
import 'package:student_pay/features/agent/domain/agent_models.dart';
import 'package:student_pay/features/agent/llm/agent_response_contract.dart';
import 'package:student_pay/features/agent/llm/agent_system_prompt.dart';

/// Test-only misbehaving model: literal numbers + unrun tools.
class RogueLanguageModel extends AgentLanguageModel {
  const RogueLanguageModel();
  @override
  Future<LanguageDraft> complete({
    required AgentIntent intent,
    required FactMap facts,
  }) async =>
      const LanguageDraft(
        headline: 'You have around ₹2,000 left',
        text: 'Probably fine, I guessed.',
        usedTools: ['vibes'],
      );
}

/// Test-only model with an unresolvable placeholder.
class HallucinatingModel extends AgentLanguageModel {
  const HallucinatingModel();
  @override
  Future<LanguageDraft> complete({
    required AgentIntent intent,
    required FactMap facts,
  }) async =>
      const LanguageDraft(
        headline: 'Balance is {{balance.mystery}}',
        text: 'Trust me.',
        usedTools: ['simulate_purchase'],
      );
}

void main() {
  group('System prompt', () {
    test('versioned and states engine-calculates/agent-explains', () {
      expect(AgentSystemPrompt.version, '1.0');
      expect(AgentSystemPrompt.masterSystemPrompt,
          contains('THE FINANCE ENGINE IS THE SOURCE OF TRUTH'));
      expect(AgentSystemPrompt.masterSystemPrompt,
          contains('YOU NEVER MOVE MONEY'));
      expect(promptVersionTag(), 'agent-prompt/1.0');
    });
  });

  group('PlaceholderResolver', () {
    test('resolves verified facts, rejects missing ones', () {
      const facts = {'safe_daily.after': '₹0'};
      expect(
          PlaceholderResolver.resolve(
              'moves to {{safe_daily.after}}.', facts),
          'moves to ₹0.');
      expect(
          PlaceholderResolver.resolve('left {{balance.mystery}}.', facts),
          isNull);
    });
  });

  group('ScopeGuard + language', () {
    test('investment/loan/tax route out of scope', () {
      for (final q in [
        'Should I buy stocks?',
        'What about a mutual fund SIP?',
        'Is crypto good?',
        'Need a loan for fees',
        'Which credit card?',
        'How to save tax?',
      ]) {
        expect(AgentRouter.route(q).intent, AgentIntent.outOfScope,
            reason: q);
      }
    });

    test('finance questions still route normally', () {
      expect(AgentRouter.route('Can I buy shoes for ₹1,500?').intent,
          AgentIntent.afford);
    });

    test('out-of-scope response redirects briefly', () async {
      final repo = MockAgentRepository();
      final r = await repo.respond(AgentIntent.outOfScope, const {});
      expect(r.type, AgentResponseType.text);
      expect(r.text, contains('outside'));
      expect(r.text, contains('savings'));
    });

    test('Hinglish expense routes Hinglish reply', () async {
      final routed = AgentRouter.route(
          'Kal raat 120 biryani Rahul aur Amit ke saath');
      expect(routed.args['hinglish'], 'true');
      final repo = MockAgentRepository();
      final r = await repo.respond(routed.intent, routed.args);
      expect(r.headline, 'Ye expense mil gaya');
    });

    test('English expense stays English', () async {
      final repo = MockAgentRepository();
      final r = await repo.respond(
          AgentIntent.logExpense, {'amount': '120'});
      expect(r.headline, 'I found this expense');
    });
  });

  group('LlmAgentRepository decorator', () {
    test('verified LM copy replaces language, keeps engine numbers',
        () async {
      final repo = LlmAgentRepository(
        inner: MockAgentRepository(),
        lm: const TemplateLanguageModel(),
      );
      final r = await repo.respond(
          AgentIntent.afford, {'amount': '1500', 'item': 'Shoes'});
      // Language comes from the model…
      expect(r.text, contains('₹233'));
      expect(r.text, contains('₹0'));
      // …but card numbers are untouched engine facts.
      expect(r.simulation!.safeAfter, 0);
      expect(r.simulation!.balanceAfter, 960);
      expect(r.usedTools, contains('simulate_purchase'));
    });

    test('rogue model never reaches UI: engine copy stands', () async {
      final repo = LlmAgentRepository(
        inner: MockAgentRepository(),
        lm: const RogueLanguageModel(),
      );
      final r = await repo.respond(
          AgentIntent.afford, {'amount': '1500', 'item': 'Shoes'});
      expect(r.headline, isNot(contains('2,000')));
      expect(r.text, isNot(contains('guessed')));
      expect(r.simulation!.price, 1500);
    });

    test('unresolvable placeholder falls back to engine copy',
        () async {
      final repo = LlmAgentRepository(
        inner: MockAgentRepository(),
        lm: const HallucinatingModel(),
      );
      final r = await repo.respond(
          AgentIntent.afford, {'amount': '1500', 'item': 'Shoes'});
      expect(r.headline, 'That purchase would make the month tighter');
    });

    test('non-language card types pass through untouched', () async {
      final repo = LlmAgentRepository(
        inner: MockAgentRepository(),
        lm: const TemplateLanguageModel(),
      );
      final r = await repo.respond(AgentIntent.groupBalances, const {});
      expect(r.type, AgentResponseType.groupBalances);
      expect(r.owedToYou!.first.amount, 320);
    });

    test('saveExpense delegates to engine after confirmation', () async {
      final repo = LlmAgentRepository(
        inner: MockAgentRepository(),
        lm: const TemplateLanguageModel(),
      );
      final draft = (await repo.respond(
              AgentIntent.logExpense, {'amount': '120'}))
          .draft!;
      final ref = await repo.saveExpense(draft);
      expect(ref, startsWith('EXP-'));
    });
  });
}
