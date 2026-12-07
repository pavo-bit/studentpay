import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../domain/agent_models.dart';

/// Time-aware greeting derived from the finance condition — never a
/// hardcoded positive message.
String agentGreeting(String condition) {
  final hour = DateTime.now().hour;
  final dayPart = hour < 12
      ? 'morning'
      : hour < 17
          ? 'afternoon'
          : 'evening';
  return switch (condition) {
    'critical' =>
      'Good $dayPart, Mayuresh 👋\nYour current pace may leave you short before your next allowance.',
    'heavy' =>
      "Good $dayPart, Mayuresh 👋\nYou've had a heavier spending day. Let's see what changed.",
    'elevated' =>
      'Good $dayPart, Mayuresh 👋\nYour spending is a little higher than usual.',
    _ =>
      'Good $dayPart, Mayuresh 👋\nYour money is looking stable this week.',
  };
}

/// Money text that tweens between values on real data change.
/// Respects reduced-motion via [MediaQuery.disableAnimations].
class AnimatedMoney extends StatelessWidget {
  final double value;
  final TextStyle? style;
  const AnimatedMoney(this.value, {super.key, this.style});

  @override
  Widget build(BuildContext context) {
    final reduce =
        MediaQuery.of(context).disableAnimations;
    if (reduce) {
      return Text(inr(value), style: style);
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: value, end: value),
      duration: const Duration(milliseconds: 350),
      builder: (_, v, child) => Text(inr(v), style: style),
    );
  }
}

class AgentHeader extends StatelessWidget {
  final AgentStatus status;
  final VoidCallback onMenu;
  const AgentHeader(
      {super.key, required this.status, required this.onMenu});

  (String, Color) get _status => switch (status) {
        AgentStatus.ready => ('Ready', AppColors.success),
        AgentStatus.analyzing => ('Analyzing', AppColors.primary),
        AgentStatus.offline => ('Offline', AppColors.caption),
        AgentStatus.error => ('Error', AppColors.critical),
      };

  @override
  Widget build(BuildContext context) {
    final s = _status;
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [
              AppColors.primary,
              AppColors.balanceEnd,
            ]),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Icon(Icons.smart_toy_outlined,
              color: Colors.white, size: 24),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(AppBrand.agentName,
                  style: AppTextStyles.sectionTitle()),
              Text('Your financial co-pilot',
                  style: AppTextStyles.secondary()),
            ],
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration:
                  BoxDecoration(color: s.$2, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(s.$1,
                semanticsLabel: 'Agent status ${s.$1}',
                style: TextStyle(
                    color: s.$2,
                    fontWeight: FontWeight.w700,
                    fontSize: 12)),
          ],
        ),
        IconButton(
          icon: const Icon(Icons.more_vert_rounded,
              color: AppColors.ink),
          tooltip: 'Agent options',
          onPressed: onMenu,
        ),
      ],
    );
  }
}

class AgentSnapshotCard extends StatelessWidget {
  final AgentSnapshot snapshot;
  const AgentSnapshotCard({super.key, required this.snapshot});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedMoney(snapshot.available,
                    style: AppTextStyles.moneyMedium()),
                Text('Available',
                    style: AppTextStyles.secondary()),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${snapshot.daysTillAllowance} days',
                    style: AppTextStyles.moneyMedium()),
                Text('Till allowance',
                    style: AppTextStyles.secondary()),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class AgentHealthCard extends StatelessWidget {
  final AgentSnapshot snapshot;
  const AgentHealthCard({super.key, required this.snapshot});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Financial health',
                    style: AppTextStyles.cardTitle()),
                const SizedBox(height: 4),
                Text(
                    '${snapshot.healthScore} / 100 · ${snapshot.healthLabel}',
                    style: const TextStyle(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w800,
                        fontSize: 15)),
                Text('Condition: ${snapshot.condition}',
                    style: AppTextStyles.caption()),
              ],
            ),
          ),
          SizedBox(
            width: 64,
            height: 64,
            child: CircularProgressIndicator(
              value: snapshot.healthScore / 100,
              strokeWidth: 8,
              backgroundColor: AppColors.surfaceVariant,
              color: AppColors.primary,
              semanticsLabel:
                  'Financial health ${snapshot.healthScore} of 100',
            ),
          ),
        ],
      ),
    );
  }
}

class AgentQuickAction {
  final String title;
  final String? subtitle;
  final IconData icon;
  final AgentIntent intent;
  final Map<String, String> args;
  final String prompt;
  const AgentQuickAction({
    required this.title,
    this.subtitle,
    required this.icon,
    required this.intent,
    this.args = const {},
    required this.prompt,
  });
}

const agentQuickActions = [
  AgentQuickAction(
    title: 'Can I afford something?',
    subtitle: 'Check before you spend',
    icon: Icons.shopping_bag_outlined,
    intent: AgentIntent.afford,
    args: {'amount': '1500', 'item': 'Shoes'},
    prompt: 'Can I buy these shoes for ₹1,500?',
  ),
  AgentQuickAction(
    title: 'How much can I spend today?',
    icon: Icons.today_outlined,
    intent: AgentIntent.safeToday,
    prompt: 'How much can I spend today?',
  ),
  AgentQuickAction(
    title: 'Why am I running out?',
    icon: Icons.trending_down_rounded,
    intent: AgentIntent.whyRunningOut,
    prompt: 'Why am I running out of money?',
  ),
  AgentQuickAction(
    title: 'Help me save',
    icon: Icons.savings_outlined,
    intent: AgentIntent.goalStatus,
    prompt: 'How is my phone goal going?',
  ),
  AgentQuickAction(
    title: 'Split an expense',
    icon: Icons.group_outlined,
    intent: AgentIntent.groupBalances,
    prompt: 'Who owes me money?',
  ),
];

class AgentQuickActionGrid extends StatelessWidget {
  final void Function(AgentQuickAction) onTap;
  final bool primaryFirst;
  const AgentQuickActionGrid(
      {super.key, required this.onTap, this.primaryFirst = true});

  @override
  Widget build(BuildContext context) {
    final first = agentQuickActions.first;
    final rest = agentQuickActions.skip(1).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          onTap: () => onTap(first),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: const BoxDecoration(
                  color: AppColors.primarySoft,
                  shape: BoxShape.circle,
                ),
                child: Icon(first.icon,
                    color: AppColors.primary, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(first.title,
                        style: AppTextStyles.cardTitle()),
                    if (first.subtitle != null)
                      Text(first.subtitle!,
                          style: AppTextStyles.secondary()),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_rounded,
                  color: AppColors.caption),
            ],
          ),
        ),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate:
              const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.35,
          ),
          itemCount: rest.length,
          itemBuilder: (_, i) {
            final a = rest[i];
            return AppCard(
              padding: const EdgeInsets.all(14),
              onTap: () => onTap(a),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(a.icon,
                      color: AppColors.primary, size: 24),
                  const SizedBox(height: 8),
                  Flexible(
                    child: Text(
                      a.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          height: 1.3),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Real processing card: per-tool pending → active → done.
/// Active rows show a small spinner; done rows show ✓. No typing dots.
class AgentProcessingCard extends StatelessWidget {
  final AgentProcessingState pipeline;
  final List<ToolStep> steps;
  const AgentProcessingCard(
      {super.key, required this.pipeline, required this.steps});

  String get _title => switch (pipeline) {
        AgentProcessingState.submitting => 'Submitting…',
        AgentProcessingState.loadingContext =>
          'Analyzing your finances…',
        AgentProcessingState.runningTools =>
          'Checking purchase impact…',
        AgentProcessingState.buildingResponse =>
          'Preparing your answer…',
        AgentProcessingState.verifyingResponse =>
          'Verifying the numbers…',
        _ => 'Working…',
      };

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_title, style: AppTextStyles.cardTitle()),
          const SizedBox(height: 12),
          ...steps.map((s) => Padding(
                padding:
                    const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    switch (s.state) {
                      ToolStepState.done => const Icon(
                          Icons.check_circle_rounded,
                          color: AppColors.success,
                          size: 20),
                      ToolStepState.active => const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: AppColors.primary)),
                      ToolStepState.pending => const Icon(
                          Icons.radio_button_unchecked_rounded,
                          color: AppColors.caption,
                          size: 20),
                    },
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(s.label,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: s.state ==
                                    ToolStepState.done
                                ? FontWeight.w700
                                : FontWeight.w400,
                            color: s.state ==
                                    ToolStepState.pending
                                ? AppColors.secondaryText
                                : AppColors.ink,
                          )),
                    ),
                  ],
                ),
              )),
        ],
      ),
    );
  }
}

/// Bottom composer: text + send (+ mic affordance), keyboard-safe,
/// preserves text on error, blocks duplicate submission while locked.
class AgentInput extends StatefulWidget {
  final bool locked;
  final ValueChanged<String> onSend;
  const AgentInput(
      {super.key, required this.locked, required this.onSend});

  @override
  State<AgentInput> createState() => AgentInputState();
}

class AgentInputState extends State<AgentInput> {
  final _ctrl = TextEditingController();
  bool _canSend = false;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(
        () => setState(() => _canSend = _ctrl.text.trim().isNotEmpty));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_canSend || widget.locked) return;
    widget.onSend(_ctrl.text);
    _ctrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: AppColors.divider)),
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  hintText: 'Ask ${AppBrand.name} anything…',
                  filled: true,
                  fillColor: AppColors.background,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(24),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.mic_none_rounded,
                  color: AppColors.secondaryText),
              tooltip: 'Voice input (coming soon)',
              onPressed: () => ScaffoldMessenger.of(context)
                  .showSnackBar(const SnackBar(
                      content: Text(
                          'Voice input is coming soon — type for now.'))),
            ),
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: (_canSend && !widget.locked)
                    ? AppColors.primary
                    : AppColors.divider,
                shape: BoxShape.circle,
              ),
              child: widget.locked
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: Colors.white),
                    )
                  : IconButton(
                      icon: const Icon(Icons.arrow_upward_rounded,
                          color: Colors.white),
                      tooltip: 'Send',
                      onPressed:
                          _canSend ? _submit : null,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
