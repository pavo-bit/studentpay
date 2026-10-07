import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../domain/agent_models.dart';
import 'agent_widgets.dart';

/// Renders one structured [AgentResponse] as typed cards — never a wall
/// of chat bubbles. [onAction] handles card actions; [onWhy] opens the
/// Why-this panel; [onChip] sends a clarification option.
class AgentResponseView extends StatelessWidget {
  final AgentResponse response;
  final ValueChanged<AgentAction> onAction;
  final VoidCallback onWhy;
  final ValueChanged<String>? onChip;
  const AgentResponseView({
    super.key,
    required this.response,
    required this.onAction,
    required this.onWhy,
    this.onChip,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        switch (response.type) {
          AgentResponseType.purchaseSimulation =>
            _SimulationCard(response: response, onWhy: onWhy),
          AgentResponseType.safeSpend =>
            _SafeSpendCard(response: response, onWhy: onWhy),
          AgentResponseType.spendingBreakdown =>
            _BreakdownCard(response: response, onWhy: onWhy),
          AgentResponseType.goalProgress =>
            _GoalCard(response: response, onWhy: onWhy),
          AgentResponseType.expenseDraft =>
            _DraftCard(response: response, onAction: onAction),
          AgentResponseType.groupBalances =>
            _BalancesCard(response: response, onAction: onAction),
          AgentResponseType.clarification => _ClarifyCard(
              response: response,
              onChip: onChip ?? (_) {},
            ),
          AgentResponseType.error => const _ErrorCard(),
          AgentResponseType.offlineFallback =>
            _OfflineCard(response: response),
          AgentResponseType.text => _TextCard(response: response),
        },
        if (response.actions.isNotEmpty &&
            response.type != AgentResponseType.expenseDraft &&
            response.type != AgentResponseType.error &&
            response.type != AgentResponseType.clarification)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: response.actions
                  .map((a) => _ActionButton(
                      action: a,
                      onTap: () => onAction(a)))
                  .toList(),
            ),
          ),
      ],
    );
  }
}

class _ActionButton extends StatelessWidget {
  final AgentAction action;
  final VoidCallback onTap;
  const _ActionButton({required this.action, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final primary = action.type == 'continue_purchase' ||
        action.type == 'save_expense' ||
        action.type == 'retry';
    if (primary) {
      return SizedBox(
        height: 48,
        child: ElevatedButton(
          onPressed: onTap,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14)),
          ),
          child: Text(action.label,
              style:
                  const TextStyle(fontWeight: FontWeight.w700)),
        ),
      );
    }
    return SizedBox(
      height: 48,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primary,
          side: const BorderSide(color: AppColors.divider),
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14)),
        ),
        child: Text(action.label,
            style: const TextStyle(fontWeight: FontWeight.w700)),
      ),
    );
  }
}

class _WhyButton extends StatelessWidget {
  final VoidCallback onWhy;
  const _WhyButton({required this.onWhy});

  @override
  Widget build(BuildContext context) {
    return TextButton(
      style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: const Size(0, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      onPressed: onWhy,
      child: const Text('Why this? →',
          style: TextStyle(
              color: AppColors.primary,
              fontWeight: FontWeight.w700,
              fontSize: 13)),
    );
  }
}

Widget _kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: AppTextStyles.secondary()),
          Text(v,
              style:
                  const TextStyle(fontWeight: FontWeight.w700)),
        ],
      ),
    );

// ---------- Purchase simulation (flagship) ----------

class _SimulationCard extends StatelessWidget {
  final AgentResponse response;
  final VoidCallback onWhy;
  const _SimulationCard({required this.response, required this.onWhy});

  @override
  Widget build(BuildContext context) {
    final s = response.simulation!;
    final tight = s.verdict.toLowerCase() == 'tight';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: const BoxDecoration(
                      color: AppColors.primarySoft,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                        Icons.shopping_bag_outlined,
                        color: AppColors.primary,
                        size: 26),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Text(s.item,
                            style:
                                AppTextStyles.sectionTitle()),
                        Text(s.category,
                            style: AppTextStyles.secondary()),
                      ],
                    ),
                  ),
                  Text(inr(s.price),
                      style: AppTextStyles.moneyMedium()),
                ],
              ),
              const Divider(height: 28),
              Text('Your current situation',
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 6),
              _situationRow('Available now', s.balanceBefore,
                  'Safe today', s.safeBefore, s.runOutBefore),
              const SizedBox(height: 14),
              Text('After this purchase',
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 6),
              _situationRow('Remaining', s.balanceAfter,
                  'Safe today', s.safeAfter, s.runOutAfter,
                  animateAfter: true),
            ],
          ),
        ),
        const SizedBox(height: 10),
        AppCard(
          color: tight
              ? AppColors.warningBg
              : AppColors.successBg,
          border: Border.all(
              color: tight
                  ? AppColors.warningBorder
                  : AppColors.success.withValues(alpha: 0.3)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                  tight
                      ? Icons.warning_amber_rounded
                      : Icons.check_circle_rounded,
                  color: tight
                      ? AppColors.warning
                      : AppColors.success,
                  size: 26),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment:
                      CrossAxisAlignment.start,
                  children: [
                    // Label + color, never color alone.
                    Text('Verdict: ${s.verdict}',
                        style: AppTextStyles.cardTitle()),
                    const SizedBox(height: 4),
                    Text(s.verdictText,
                        style: AppTextStyles.body()),
                    Text(
                        'Goal delayed ~${s.goalDelayDays} days at this pace.',
                        style: AppTextStyles.secondary()),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: _WhyButton(onWhy: onWhy),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _situationRow(String l1, double v1, String l2, double v2,
      String runOut,
      {bool animateAfter = false}) {
    Widget money(double v) => animateAfter
        ? AnimatedMoney(v, style: AppTextStyles.moneyMedium())
        : Text(inr(v), style: AppTextStyles.moneyMedium());
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l1, style: AppTextStyles.secondary()),
              money(v1),
            ],
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l2, style: AppTextStyles.secondary()),
              money(v2),
              Text('Run-out $runOut',
                  style: AppTextStyles.caption()),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------- Safe to spend ----------

class _SafeSpendCard extends StatelessWidget {
  final AgentResponse response;
  final VoidCallback onWhy;
  const _SafeSpendCard({required this.response, required this.onWhy});

  @override
  Widget build(BuildContext context) {
    // Repo-guaranteed: every safeSpend response carries engine figures.
    final data = response.safeSpend!;
    final spent = data.spent;
    final safe = data.safe;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text('You can safely spend about',
              style: AppTextStyles.secondary()),
          AnimatedMoney(safe,
              style: const TextStyle(
                  fontSize: 40,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1,
                  color: AppColors.ink)),
          Text('today.', style: AppTextStyles.secondary()),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: data.progress,
              minHeight: 10,
              backgroundColor: AppColors.surfaceVariant,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
              '${inr(spent)} spent · ${inr(data.remaining)} of ${inr(safe)} room used',
              style: AppTextStyles.caption()),
          const SizedBox(height: 8),
          const Text("You're on track.",
              style:
                  TextStyle(fontWeight: FontWeight.w700)),
          Text('Your spending today is within your safe daily budget.',
              textAlign: TextAlign.center,
              style: AppTextStyles.secondary()),
          Align(
            alignment: Alignment.centerLeft,
            child: _WhyButton(onWhy: onWhy),
          ),
        ],
      ),
    );
  }
}

// ---------- Run-out diagnostic ----------

class _BreakdownCard extends StatelessWidget {
  final AgentResponse response;
  final VoidCallback onWhy;
  const _BreakdownCard({required this.response, required this.onWhy});

  @override
  Widget build(BuildContext context) {
    final drivers = response.drivers ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(response.headline,
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 4),
              Text(response.text,
                  style: AppTextStyles.secondary()),
              const SizedBox(height: 12),
              ...drivers.map((d) => Padding(
                    padding:
                        const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Text(d.rank,
                            style: const TextStyle(
                                color: AppColors.caption,
                                fontWeight: FontWeight.w800)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment:
                                CrossAxisAlignment.start,
                            children: [
                              Text(d.title,
                                  style: const TextStyle(
                                      fontWeight:
                                          FontWeight.w700)),
                              Text(d.detail,
                                  style:
                                      AppTextStyles.secondary()),
                            ],
                          ),
                        ),
                        Text(inr(d.amount),
                            style: const TextStyle(
                                fontWeight: FontWeight.w800)),
                      ],
                    ),
                  )),
            ],
          ),
        ),
        if (response.biggestLever != null) ...[
          const SizedBox(height: 10),
          AppCard(
            color: AppColors.successBg,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Biggest lever',
                    style: AppTextStyles.cardTitle()),
                const SizedBox(height: 4),
                Text(response.biggestLever!,
                    style: AppTextStyles.body()),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _WhyButton(onWhy: onWhy),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ---------- Goal ----------

class _GoalCard extends StatelessWidget {
  final AgentResponse response;
  final VoidCallback onWhy;
  const _GoalCard({required this.response, required this.onWhy});

  @override
  Widget build(BuildContext context) {
    final g = response.goal!;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(g.name, style: AppTextStyles.sectionTitle()),
          Text('${inr(g.target)} target',
              style: AppTextStyles.secondary()),
          const SizedBox(height: 10),
          Center(
            child: Text('${g.progressPct}%',
                style: AppTextStyles.moneyLarge(
                    color: AppColors.primary))),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: g.progressPct / 100),
              duration: const Duration(milliseconds: 350),
              builder: (_, v, child) =>
                  LinearProgressIndicator(
                value: v,
                minHeight: 10,
                backgroundColor:
                    AppColors.surfaceVariant,
                color: AppColors.primary,
              ),
            ),
          ),
          const SizedBox(height: 12),
          _kv('Saved so far', inr(g.saved)),
          _kv('Remaining', inr(g.remaining)),
          _kv('Projected date', g.projectedDate),
          const SizedBox(height: 8),
          Text(g.paceNote,
              style:
                  const TextStyle(fontWeight: FontWeight.w700)),
          Text(response.text,
              style: AppTextStyles.secondary()),
          Align(
            alignment: Alignment.centerLeft,
            child: _WhyButton(onWhy: onWhy),
          ),
        ],
      ),
    );
  }
}

// ---------- Expense draft + confirmation ----------

class _DraftCard extends StatelessWidget {
  final AgentResponse response;
  final ValueChanged<AgentAction> onAction;
  const _DraftCard({required this.response, required this.onAction});

  @override
  Widget build(BuildContext context) {
    final d = response.draft!;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Expense Draft',
              style: AppTextStyles.cardTitle()),
          const SizedBox(height: 8),
          Center(
            child: Text(inr(d.total),
                style: AppTextStyles.moneyLarge()),
          ),
          Center(
              child: Text('${d.title} · ${d.whenLabel} · ${d.category}',
                  style: AppTextStyles.secondary())),
          const Divider(height: 28),
          Text('Participants',
              style: AppTextStyles.cardTitle()),
          Text(d.participants.join(' · '),
              style: AppTextStyles.body()),
          Text('Equal split',
              style: AppTextStyles.secondary()),
          const SizedBox(height: 8),
          _kv('Your share', inr(d.yourShare)),
          for (final e in d.owesYou.entries)
            _kv('${e.key} owes', inr(e.value)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: SecondaryButton(
                    label: 'Edit',
                    onPressed: () => onAction(const AgentAction(
                        'edit_draft', 'Edit'))),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 52,
                  child: ElevatedButton(
                    onPressed: () => onAction(
                        const AgentAction(
                            'save_expense', 'Save')),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(16)),
                    ),
                    child: const Text('Save',
                        style: TextStyle(
                            fontWeight: FontWeight.w700)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// "Save this expense?" — explicit confirmation, never silent mutation.
class SaveExpenseConfirmSheet extends StatelessWidget {
  final ExpenseDraft draft;
  final VoidCallback onCancel;
  final VoidCallback onSave;
  const SaveExpenseConfirmSheet({
    super.key,
    required this.draft,
    required this.onCancel,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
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
            const SizedBox(height: 16),
            Text('Save this expense?',
                textAlign: TextAlign.center,
                style: AppTextStyles.sectionTitle()),
            const SizedBox(height: 6),
            Text(
                '${inr(draft.total)} · ${draft.title}\n${draft.participants.join(' + ')}\nEqual split — your share ${inr(draft.yourShare)}',
                textAlign: TextAlign.center,
                style: AppTextStyles.secondary()),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                    child: SecondaryButton(
                        label: 'Cancel',
                        onPressed: onCancel)),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      onPressed: onSave,
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            AppColors.primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(
                                    16)),
                      ),
                      child: const Text('Save expense',
                          style: TextStyle(
                              fontWeight: FontWeight.w700)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- Group balances ----------

class _BalancesCard extends StatelessWidget {
  final AgentResponse response;
  final ValueChanged<AgentAction> onAction;
  const _BalancesCard({required this.response, required this.onAction});

  @override
  Widget build(BuildContext context) {
    Widget person(OwedPerson p, String sub) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              CircleAvatar(
                radius: 21,
                backgroundColor: AppColors.primarySoft,
                child: Text(p.name[0],
                    style: const TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment:
                      CrossAxisAlignment.start,
                  children: [
                    Text(p.name,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14)),
                    Text(sub,
                        style: AppTextStyles.caption()),
                  ],
                ),
              ),
              Text(inr(p.amount),
                  style: const TextStyle(
                      fontWeight: FontWeight.w800)),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('People who owe you',
                  style: AppTextStyles.cardTitle()),
              for (final p in response.owedToYou ?? [])
                person(p, '${p.pendingCount} pending expenses'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('You owe',
                  style: AppTextStyles.cardTitle()),
              for (final p in response.youOwe ?? [])
                person(p, 'To settle'),
            ],
          ),
        ),
      ],
    );
  }
}

// ---------- Clarification / error / offline / text ----------

class _ClarifyCard extends StatelessWidget {
  final AgentResponse response;
  final ValueChanged<String> onChip;
  const _ClarifyCard({required this.response, required this.onChip});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(response.headline,
              style: AppTextStyles.cardTitle()),
          const SizedBox(height: 4),
          Text(response.text,
              style: AppTextStyles.secondary()),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: (response.options ?? const [])
                .map((o) => ActionChip(
                      label: Text(o),
                      onPressed: () => onChip(o),
                    ))
                .toList(),
          ),
          const SizedBox(height: 4),
          Text('I never guess amounts — pick one or type it.',
              style: AppTextStyles.caption()),
        ],
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard();

  @override
  Widget build(BuildContext context) {
    return AppCard(
      color: AppColors.criticalBg,
      border: Border.all(
          color: AppColors.critical.withValues(alpha: 0.3)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("I couldn't complete that right now",
              style: AppTextStyles.cardTitle()),
          const SizedBox(height: 4),
          Text('Your financial data is still safe.',
              style: AppTextStyles.body()),
        ],
      ),
    );
  }
}

class _OfflineCard extends StatelessWidget {
  final AgentResponse response;
  const _OfflineCard({required this.response});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.wifi_off_rounded,
                  color: AppColors.caption),
              const SizedBox(width: 8),
              Text(response.headline,
                  style: AppTextStyles.cardTitle()),
            ],
          ),
          const SizedBox(height: 6),
          Text(response.text,
              style: AppTextStyles.secondary()),
        ],
      ),
    );
  }
}

class _TextCard extends StatelessWidget {
  final AgentResponse response;
  const _TextCard({required this.response});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(response.headline,
              style: AppTextStyles.cardTitle()),
          const SizedBox(height: 4),
          Text(response.text,
              style: AppTextStyles.secondary()),
        ],
      ),
    );
  }
}

// ---------- Why this panel ----------

/// Bottom sheet revealing tools, key numbers and calculation source.
/// Never exposes keys, secrets or raw private data.
class WhyThisSheet extends StatelessWidget {
  final AgentResponse response;
  final ScrollController? scrollController;
  const WhyThisSheet(
      {super.key, required this.response, this.scrollController});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          controller: scrollController,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment:
                CrossAxisAlignment.stretch,
            children: [
              Center(
                  child: Container(
                      width: 44,
                      height: 5,
                      decoration: BoxDecoration(
                          color: AppColors.divider,
                          borderRadius:
                              BorderRadius.circular(4)))),
              const SizedBox(height: 16),
              Text('Why this answer?',
                  style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 12),
              Text('Tools used',
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 6),
              ...response.usedTools.map((t) => Padding(
                    padding: const EdgeInsets.symmetric(
                        vertical: 3),
                    child: Row(
                      children: [
                        const Icon(
                            Icons.check_circle_rounded,
                            color: AppColors.success,
                            size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                            child: Text(t,
                                style:
                                    AppTextStyles.body())),
                      ],
                    ),
                  )),
              const SizedBox(height: 12),
              Text('Key numbers',
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 6),
              ..._numbersFor(response)
                  .map((e) => _kv(e.$1, e.$2)),
              const SizedBox(height: 12),
              Text('Calculation source',
                  style: AppTextStyles.cardTitle()),
              const SizedBox(height: 4),
              Text(
                  "These numbers were calculated by ${AppBrand.name}'s deterministic financial engine using your current financial data. The AI did not calculate these figures.",
                  style: AppTextStyles.secondary()),
            ],
          ),
        ),
      ),
    );
  }

  List<(String, String)> _numbersFor(AgentResponse r) {
    final s = r.simulation;
    if (s != null) {
      return [
        ('Current safe daily budget', inr(s.safeBefore)),
        ('After purchase', inr(s.safeAfter)),
        ('Run-out before', s.runOutBefore),
        ('Run-out after', s.runOutAfter),
        ('Goal delay', '${s.goalDelayDays} days'),
      ];
    }
    if (r.goal != null) {
      return [
        ('Saved', inr(r.goal!.saved)),
        ('Remaining', inr(r.goal!.remaining)),
        ('Progress', '${r.goal!.progressPct}%'),
      ];
    }
    if (r.draft != null) {
      return [
        ('Total', inr(r.draft!.total)),
        ('Your share', inr(r.draft!.yourShare)),
      ];
    }
    return [(r.headline, r.text)];
  }
}
