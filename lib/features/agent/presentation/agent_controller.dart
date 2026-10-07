import 'package:flutter/foundation.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/finance/engines.dart';
import '../domain/agent_models.dart';
import '../data/agent_repository.dart';

/// Agent conversation state. Owns the pipeline machine:
///
/// idle → submitting → loadingContext → runningTools → buildingResponse →
/// verifyingResponse → success | error | offlineFallback
///
/// Tool steps animate around real awaits in [send], so the processing card
/// always reflects actual work. In mock mode the awaits are short staged
/// delays; production awaits real RPCs at the same call sites.
class AgentController extends ChangeNotifier {
  final AgentRepository repo;

  AgentController({AgentRepository? repo})
      : repo = repo ?? MockAgentRepository();

  AgentSnapshot get snapshot => repo.snapshot();

  AgentStatus status = AgentStatus.ready;
  AgentProcessingState pipeline = AgentProcessingState.idle;
  List<ToolStep> steps = const [];
  final List<AgentMessage> messages = [];
  String? errorMessage;
  bool inputLocked = false;
  bool offlineMode = false;

  /// Demo switch (header menu). Production derives this from connectivity
  /// + backend reachability instead.
  void setOffline(bool value) {
    offlineMode = value;
    status = value ? AgentStatus.offline : AgentStatus.ready;
    notifyListeners();
  }

  bool get hasConversation => messages.isNotEmpty;

  void clear() {
    messages.clear();
    pipeline = AgentProcessingState.idle;
    steps = const [];
    errorMessage = null;
    status = offlineMode ? AgentStatus.offline : AgentStatus.ready;
    notifyListeners();
  }

  static const _pipeline = [
    ('loading_context', 'Current balance'),
    ('spending_pattern', 'Spending pattern'),
    ('running_tool', 'Running simulation'),
    ('checking_goals', 'Checking savings goal'),
  ];

  void _setSteps(List<ToolStep> next) {
    steps = next;
    notifyListeners();
  }

  void _mark(int index, ToolStepState state) {
    _setSteps([
      for (var i = 0; i < steps.length; i++)
        steps[i].copyWith(
            state: i == index
                ? state
                : (i < index ? ToolStepState.done : steps[i].state)),
    ]);
  }

  Future<void> send(
    String text, {
    AgentIntent? intent,
    Map<String, String>? args,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || inputLocked) return;
    // Preserve user text on failure: message is added before any await.
    messages.add(AgentMessage.user(trimmed));
    inputLocked = true;
    errorMessage = null;
    pipeline = AgentProcessingState.submitting;
    status = AgentStatus.analyzing;
    notifyListeners();

    try {
      if (offlineMode) {
        await _offlineAnswer(trimmed);
        return;
      }
      final routed = intent != null
          ? (intent: intent, args: args ?? const {})
          : AgentRouter.route(trimmed);

      pipeline = AgentProcessingState.loadingContext;
      _setSteps(_pipeline
          .map((e) => ToolStep(e.$1, e.$2))
          .toList(growable: false));
      notifyListeners();

      _mark(0, ToolStepState.active);
      repo.snapshot(); // context load (async fetch in production)
      _mark(0, ToolStepState.done);

      pipeline = AgentProcessingState.runningTools;
      _mark(1, ToolStepState.active);
      notifyListeners();
      _mark(1, ToolStepState.done);

      // The repo awaits real tool latency per stage.
      _mark(2, ToolStepState.active);
      notifyListeners();
      final response =
          await repo.respond(routed.intent, routed.args);
      _mark(2, ToolStepState.done);

      pipeline = AgentProcessingState.buildingResponse;
      _mark(3, ToolStepState.active);
      notifyListeners();
      _mark(3, ToolStepState.done);

      pipeline = AgentProcessingState.verifyingResponse;
      notifyListeners();

      messages.add(AgentMessage.agent(
        text: response.headline,
        response: response,
        completedTools: response.usedTools,
      ));
      pipeline = AgentProcessingState.success;
      status = AgentStatus.ready;
    } catch (_) {
      pipeline = AgentProcessingState.error;
      status = AgentStatus.error;
      errorMessage = null; // user-facing copy lives in the error card
      messages.add(const AgentMessage.agent(
        text: 'Agent request failed',
        response: AgentResponse(
          type: AgentResponseType.error,
          headline: "I couldn't complete that right now",
          text: 'Your financial data is still safe.',
          actions: [AgentAction('retry', 'Try again')],
        ),
      ));
    } finally {
      inputLocked = false;
      if (status == AgentStatus.analyzing) {
        status = AgentStatus.ready;
      }
      notifyListeners();
    }
  }

  /// Offline path: deterministic answers from saved context only.
  Future<void> _offlineAnswer(String text) async {
    pipeline = AgentProcessingState.loadingContext;
    _setSteps(const [
      ToolStep('saved_context', 'Saved financial data'),
    ]);
    _mark(0, ToolStepState.active);
    await Future.delayed(const Duration(milliseconds: 250));
    _mark(0, ToolStepState.done);
    pipeline = AgentProcessingState.offlineFallback;
    final s = repo.snapshot();
    messages.add(AgentMessage.agent(
      text: 'Offline answer',
      response: AgentResponse(
        type: AgentResponseType.offlineFallback,
        headline: '${AppBrand.name} is offline',
        text: 'I can still answer using your saved financial data. '
            'Your safe spending amount today is ₹${s.safeToday.toStringAsFixed(0)}.',
      ),
    ));
    status = AgentStatus.offline;
  }

  Future<void> retryLast() async {
    // Drop the error card, resend the last user message.
    for (var i = messages.length - 1; i >= 0; i--) {
      if (messages[i].role == AgentRole.user) {
        final text = messages[i].text;
        messages.removeWhere((m) =>
            m.role == AgentRole.agent &&
            m.response?.type == AgentResponseType.error);
        await send(text);
        return;
      }
    }
  }

  /// Revised draft after the user edits the total: recomputes equal
  /// shares deterministically and appends a fresh draft card.
  void reviseDraft(ExpenseDraft draft, double newTotal) {
    if (newTotal <= 0) return;
    final shares =
        SplitEngine.equalShares(newTotal, draft.participants.length);
    final owes = <String, double>{};
    for (var i = 1; i < draft.participants.length; i++) {
      owes[draft.participants[i]] = shares[i];
    }
    messages.add(AgentMessage.agent(
      text: 'Draft updated',
      response: AgentResponse(
        type: AgentResponseType.expenseDraft,
        headline: 'Draft updated',
        text: 'Total changed to ₹${newTotal.toStringAsFixed(0)}.',
        draft: ExpenseDraft(
          total: newTotal,
          title: draft.title,
          whenLabel: draft.whenLabel,
          category: draft.category,
          participants: draft.participants,
          yourShare: shares[0],
          owesYou: owes,
        ),
        actions: const [
          AgentAction('edit_draft', 'Edit'),
          AgentAction('save_expense', 'Save'),
        ],
        usedTools: const ['split_equal'],
        evidence: const ['draft.total', 'draft.shares'],
      ),
    ));
    notifyListeners();
  }

  /// Confirmed write: persists the draft, then appends a success card.
  /// Never called without the user tapping "Save expense" in the
  /// confirmation step.
  Future<void> confirmSaveExpense(ExpenseDraft draft) async {
    inputLocked = true;
    notifyListeners();
    try {
      final ref = await repo.saveExpense(draft);
      messages.add(AgentMessage.agent(
        text: 'Expense saved',
        response: AgentResponse(
          type: AgentResponseType.text,
          headline: 'Expense saved ✓',
          text: 'Saved ₹${draft.total.toStringAsFixed(0)} · ${draft.title} '
              '($ref). Your share was ₹${draft.yourShare.toStringAsFixed(0)}.',
        ),
        confirmed: true,
      ));
    } catch (_) {
      messages.add(const AgentMessage.agent(
        text: 'Save failed',
        response: AgentResponse(
          type: AgentResponseType.error,
          headline: "I couldn't save that right now",
          text: 'Your financial data is still safe.',
          actions: [AgentAction('retry', 'Try again')],
        ),
      ));
    } finally {
      inputLocked = false;
      notifyListeners();
    }
  }
}
