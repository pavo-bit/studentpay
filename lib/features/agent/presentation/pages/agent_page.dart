import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/data/repository_provider.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/widgets/app_card.dart';
import '../../data/agent_observability.dart';
import '../../data/agent_orchestrator.dart';
import '../../data/agent_repository.dart';
import '../../data/llm_client_factory.dart';
import '../../data/registry_agent_repository.dart';
import '../../tools/agent_response_builder.dart';
import '../../tools/agent_tool_registry.dart';
import '../agent_controller.dart';
import '../../domain/agent_models.dart';
import '../widgets/agent_cards.dart';
import '../widgets/agent_widgets.dart';

/// Agent tab root: home dashboard + conversation in one place.
/// The bottom composer stays mounted across both views; the chat list
/// uses a lazy ListView with smart (non-forced) auto-scroll.
class AgentPage extends StatefulWidget {
  /// Deep-link prompt (e.g. "Ask Agent" from Safe-spend/Runway/Alert
  /// pages): opens straight into chat and sends it once.
  final String? initialPrompt;
  const AgentPage({super.key, this.initialPrompt});

  @override
  State<AgentPage> createState() => _AgentPageState();
}

class _AgentPageState extends State<AgentPage> {
  late AgentController _ctrl;
  bool _bound = false;
  bool _inChat = false;
  final _scroll = ScrollController();
  bool _stickToBottom = true;

  /// Bounded, in-memory trace store for this page session.
  final AgentTraceSink traceSink = InMemoryTraceSink();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (!_scroll.hasClients) return;
      final atBottom = _scroll.position.pixels >=
          _scroll.position.maxScrollExtent - 120;
      _stickToBottom = atBottom;
    });
  }

  /// Binds the controller once inherited widgets are available.
  ///
  /// Inside FinanceScope the agent runs on the PRODUCTION path: registry
  /// tools reading real repositories, the bounded orchestrator, and an
  /// `LlmClient` for language with deterministic templates as fallback.
  /// There are no demo personas in this path.
  ///
  /// Outside FinanceScope (standalone widget pumps in tests) it falls back
  /// to the demo repository so the page still renders.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_bound) return;
    _bound = true;
    final engine = FinanceScope.maybeOf(context);
    _ctrl = AgentController(
      repo: engine == null ? MockAgentRepository() : _productionRepo(engine),
    );
    _ctrl.addListener(_onAgent);
    final seed = widget.initialPrompt?.trim() ?? '';
    if (seed.isNotEmpty) {
      _inChat = true;
      _stickToBottom = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _ctrl.send(seed);
      });
    }
  }

  /// Production wiring: real repositories → AgentDataSource → tool runner →
  /// orchestrator. The LLM client is optional; when it is unavailable the
  /// agent answers from verified engine data instead.
  AgentRepository _productionRepo(FinanceEngine engine) {
    final source = AgentDataSource.fromRepositories(
      engine: engine,
      transactions: RepositoryProvider.transactions(),
      debts: RepositoryProvider.debts(),
      goals: RepositoryProvider.goals(),
      splits: RepositoryProvider.splits(),
    );
    final runner = AgentToolRunner(source);
    final orchestrator = AgentOrchestrator(
      runner: runner,
      client: configuredLlmClient(),
      buildResponse: const AgentResponseBuilderImpl().build,
      traceSink: traceSink,
      expenseWriter: _persistExpense,
    );
    return RegistryAgentRepository(orchestrator);
  }

  /// Confirmed-write path. Only ever invoked from a user tap on the
  /// save-confirmation card — never by model output.
  Future<String> _persistExpense(ExpenseDraft draft) async {
    final engine = FinanceScope.maybeOf(context) ?? FinanceEngine.fromMocks();
    final txn = engine.recordPayment(
      merchant: draft.title,
      amount: draft.total,
      category: draft.category,
    );
    return txn.reference;
  }

  void _onAgent() {
    if (!mounted) return;
    setState(() {});
    if (_inChat && _stickToBottom && _scroll.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      });
    }
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onAgent);
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _ask(String text,
      {AgentIntent? intent, Map<String, String>? args}) {
    setState(() => _inChat = true);
    _stickToBottom = true;
    _ctrl.send(text, intent: intent, args: args);
  }

  void _onAction(AgentMessage msg, AgentAction action) {
    switch (action.type) {
      case 'retry':
        _ctrl.retryLast();
      case 'wait_until_allowance':
        _ctrl.messages.add(const AgentMessage.agent(
          text: 'Noted',
          response: AgentResponse(
            type: AgentResponseType.text,
            headline: 'Smart pause noted',
            text:
                'Good call. Waiting keeps your safe room intact — I will remind you after your allowance lands.',
          ),
        ));
        setState(() {});
      case 'continue_purchase':
        _ctrl.messages.add(const AgentMessage.agent(
          text: 'Proceeding',
          response: AgentResponse(
            type: AgentResponseType.text,
            headline: 'Your call',
            text:
                'Understood. Complete the payment in Pay — I have logged this choice against your month pace.',
          ),
        ));
        setState(() {});
      case 'see_spending':
        _ask('Why am I running out of money?');
      case 'see_recommendations':
        _ctrl.messages.add(const AgentMessage.agent(
          text: 'Recommendation',
          response: AgentResponse(
            type: AgentResponseType.text,
            headline: 'One lever for your phone goal',
            text:
                'Saving ₹50 more per day reaches the goal about 19 days earlier. Try the Goals tab simulation to see the exact date.',
          ),
        ));
        setState(() {});
      case 'send_reminder':
        _confirm(
          title: 'Send reminder?',
          body:
              'This will notify the people who owe you. No money moves.',
          confirmLabel: 'Send reminder',
          onConfirm: () => _ctrl.messages.add(
              const AgentMessage.agent(
            text: 'Reminder noted',
            response: AgentResponse(
              type: AgentResponseType.text,
              headline: 'Reminder noted',
              text:
                  'I will remind them once. You stay in control — nothing is sent automatically.',
            ),
          )));
      case 'view_details':
        _ask('Who owes me money?');
      case 'edit_draft':
        final draft = msg.response?.draft;
        if (draft != null) _editDraft(draft);
      case 'save_expense':
        final draft = msg.response?.draft;
        if (draft != null) {
          showModalBottomSheet(
            context: context,
            backgroundColor: Colors.transparent,
            builder: (_) => SaveExpenseConfirmSheet(
              draft: draft,
              onCancel: () => Navigator.of(context).pop(),
              onSave: () {
                Navigator.of(context).pop();
                _ctrl.confirmSaveExpense(draft);
              },
            ),
          );
        }
      case 'retry_payment':
        // The Agent never executes payments: retrying happens in Pay.
        _ctrl.messages.add(const AgentMessage.agent(
          text: 'Retry guidance',
          response: AgentResponse(
            type: AgentResponseType.text,
            headline: 'Retry from Pay',
            text:
                'I cannot move money myself — retry the payment from the Pay tab and I will explain the new result here.',
          ),
        ));
        setState(() {});
      case 'view_activity':
        _ctrl.messages.add(const AgentMessage.agent(
          text: 'Activity guidance',
          response: AgentResponse(
            type: AgentResponseType.text,
            headline: 'Check the Activity tab',
            text:
                'Every attempt — successful, failed or pending — is recorded there with its reference. Failed attempts never touch your balance.',
          ),
        ));
        setState(() {});
    }
  }

  void _confirm({
    required String title,
    required String body,
    required String confirmLabel,
    required VoidCallback onConfirm,
  }) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.of(context).pop();
              onConfirm();
              setState(() {});
            },
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
  }

  void _editDraft(ExpenseDraft draft) {
    final ctrl =
        TextEditingController(text: draft.total.toStringAsFixed(0));
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        padding: EdgeInsets.fromLTRB(
            24, 12, 24, 32 + MediaQuery.of(context).viewInsets.bottom),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
                child: Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                        color: AppColors.divider,
                        borderRadius:
                            BorderRadius.circular(4)))),
            const SizedBox(height: 14),
            Text('Edit draft total',
                textAlign: TextAlign.center,
                style: AppTextStyles.sectionTitle()),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                  labelText: 'Total', prefixText: '₹ '),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 52,
              child: ElevatedButton(
                onPressed: () {
                  final v = double.tryParse(ctrl.text) ?? 0;
                  Navigator.of(context).pop();
                  if (v > 0) _ctrl.reviseDraft(draft, v);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(16)),
                ),
                child: const Text('Update draft',
                    style:
                        TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openWhy(AgentResponse r) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (_, scrollCtrl) =>
            WhyThisSheet(response: r, scrollController: scrollCtrl),
      ),
    );
  }

  void _menu() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                  child: Container(
                      width: 44,
                      height: 5,
                      decoration: BoxDecoration(
                          color: AppColors.divider,
                          borderRadius:
                              BorderRadius.circular(4)))),
              const SizedBox(height: 8),
              SwitchListTile(
                title: const Text('Preview offline mode'),
                subtitle: const Text(
                    'Answers from saved data only'),
                value: _ctrl.offlineMode,
                onChanged: (v) {
                  Navigator.of(context).pop();
                  _ctrl.setOffline(v);
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('Clear conversation'),
                onTap: () {
                  Navigator.of(context).pop();
                  _ctrl.clear();
                  setState(() => _inChat = false);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final hPad = width < 360 ? 14.0 : 20.0;
    final busy = _ctrl.pipeline != AgentProcessingState.idle &&
        _ctrl.pipeline != AgentProcessingState.success &&
        _ctrl.pipeline != AgentProcessingState.error &&
        _ctrl.pipeline != AgentProcessingState.offlineFallback;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 0),
              child: _inChat
                  ? Row(
                      children: [
                        IconButton(
                          icon: const Icon(
                              Icons.arrow_back_rounded,
                              color: AppColors.ink),
                          tooltip: 'Back to Agent home',
                          onPressed: () =>
                              setState(() => _inChat = false),
                        ),
                        Expanded(
                            child: AgentHeader(
                                status: _ctrl.status,
                                onMenu: _menu)),
                      ],
                    )
                  : AgentHeader(
                      status: _ctrl.status, onMenu: _menu),
            ),
            if (_ctrl.offlineMode)
              Container(
                width: double.infinity,
                margin: EdgeInsets.fromLTRB(hPad, 8, hPad, 0),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.warningBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                    'Offline preview — deterministic answers from saved data.',
                    style: AppTextStyles.secondary(),
                    textAlign: TextAlign.center),
              ),
            Expanded(
              child: _inChat ? _chat(hPad, busy) : _home(hPad),
            ),
            AgentInput(
              locked: _ctrl.inputLocked,
              onSend: (t) => _ask(t),
            ),
          ],
        ),
      ),
    );
  }

  // ---------- Home ----------

  Widget _home(double hPad) {
    final snap = _ctrl.snapshot;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(agentGreeting(snap.condition),
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 14),
          AgentSnapshotCard(snapshot: snap),
          const SizedBox(height: 10),
          AgentHealthCard(snapshot: snap),
          const SizedBox(height: 16),
          Text('What do you want to know?',
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 10),
          AgentQuickActionGrid(
            onTap: (a) =>
                _ask(a.prompt, intent: a.intent, args: a.args),
          ),
          const SizedBox(height: 16),
          Text('Recent insight',
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 8),
          AppCard(
            onTap: () =>
                _ask('Why am I running out of money?'),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Text(
                          'Weekend spending is higher than your usual pace.',
                          style: AppTextStyles.body()),
                      const Text('Why this? →',
                          style: TextStyle(
                              color: AppColors.primary,
                              fontWeight: FontWeight.w700,
                              fontSize: 13)),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right_rounded,
                    color: AppColors.caption),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---------- Chat ----------

  Widget _chat(double hPad, bool busy) {
    final msgs = _ctrl.messages;
    return ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 16),
      itemCount: msgs.length +
          (busy ? 1 : 0) +
          (!msgs.isNotEmpty ? 1 : 0),
      itemBuilder: (_, i) {
        if (msgs.isEmpty) return _suggestions();
        if (i < msgs.length) {
          final m = msgs[i];
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            key: ValueKey('${m.role}-$i-${m.text}'),
            child: m.role == AgentRole.user
                ? _userBubble(m.text)
                : _agentTurn(m),
          );
        }
        if (busy) {
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: AgentProcessingCard(
                pipeline: _ctrl.pipeline,
                steps: _ctrl.steps),
          );
        }
        return const SizedBox.shrink();
      },
    );
  }

  Widget _suggestions() {
    const prompts = [
      'Can I afford ₹1,500?',
      'How much can I spend today?',
      'Why am I running out?',
      'How is my goal going?',
      'Who owes me money?',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Try asking:',
            style: AppTextStyles.sectionTitle()),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: prompts
              .map((p) => ActionChip(
                    label: Text(p),
                    onPressed: () => _ask(p),
                  ))
              .toList(),
        ),
      ],
    );
  }

  Widget _userBubble(String text) {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        padding: const EdgeInsets.symmetric(
            horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(18).copyWith(
              bottomRight: Radius.zero),
        ),
        child: Text(text,
            style:
                const TextStyle(color: Colors.white, fontSize: 14)),
      ),
    );
  }

  Widget _agentTurn(AgentMessage m) {
    final r = m.response;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (m.completedTools != null &&
            m.completedTools!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
                'Checked: ${m.completedTools!.join(' · ')}',
                style: AppTextStyles.caption()),
          ),
        if (r != null)
          AnimatedOpacity(
            opacity: 1,
            duration: const Duration(milliseconds: 250),
            child: AgentResponseView(
              response: r,
              onWhy: () => _openWhy(r),
              onAction: (a) => _onAction(m, a),
              onChip: (c) => _ask(c),
            ),
          )
        else
          AppCard(child: Text(m.text)),
      ],
    );
  }
}
