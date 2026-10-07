import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../shared/models.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../goals_controller.dart';
import '../widgets/goal_widgets.dart';
import 'create_goal_page.dart';
import '../widgets/goal_sheets.dart';

/// Goal details: live progress, contribution (engine-synced), deterministic
/// simulation with safe-spend impact, edit + delete (confirmed).
class GoalDetailPage extends StatefulWidget {
  final String goalId;
  final GoalsController controller;
  const GoalDetailPage(
      {super.key, required this.goalId, required this.controller});

  @override
  State<GoalDetailPage> createState() => _GoalDetailPageState();
}

class _GoalDetailPageState extends State<GoalDetailPage> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() => mounted ? setState(() {}) : null;

  Goal? get _goal {
    try {
      return widget.controller.goals
          .firstWhere((g) => g.id == widget.goalId);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final goal = _goal;
    if (goal == null) {
      return Scaffold(
        appBar: AppBar(
            leading: const BackButton(color: AppColors.ink)),
        body: const Center(
            child: Text('This goal no longer exists.')),
      );
    }
    final complete = goal.remaining <= 0;
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text(goal.name, style: AppTextStyles.sectionTitle()),
        actions: [
          IconButton(
            tooltip: 'Delete goal',
            icon: const Icon(Icons.delete_outline_rounded,
                color: AppColors.critical),
            onPressed: () => _delete(goal),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              FeaturedGoalCard(goal: goal),
              if (complete) ...[
                const SizedBox(height: 12),
                const AppCard(
                  color: AppColors.successBg,
                  child: Row(
                    children: [
                      Icon(Icons.celebration_rounded,
                          color: AppColors.success),
                      SizedBox(width: 10),
                      Expanded(
                          child: Text(
                              'Goal completed — you did it! Keep it active or start a new one.')),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              AppCard(
                child: Column(
                  children: [
                    _row('Target', inr(goal.target)),
                    _row('Current', inr(goal.current)),
                    _row('Remaining', inr(goal.remaining)),
                    _row('Target date',
                        goal.targetDateLabel ?? 'No target date'),
                    _row('Projected completion',
                        _projected(goal)),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              PrimaryButton(
                label: 'Add money',
                onPressed: complete
                    ? null
                    : () => openContributionSheet(
                          context,
                          widget.controller,
                          goal,
                          onCompleted: () => showGoalCompletion(
                            context,
                            widget.controller.goals.firstWhere(
                                (g) => g.id == goal.id),
                            () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => CreateGoalPage(
                                      controller:
                                          widget.controller)),
                            ),
                          ),
                        ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: SecondaryButton(
                        label: 'Simulate',
                        onPressed: () => _simulate(goal)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SecondaryButton(
                        label: 'Edit goal',
                        onPressed: () => _edit(goal)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              InsightCard(goal: goal),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  String _projected(Goal goal) {
    final days =
        GoalSimulationService.daysToFinish(goal.remaining, 100);
    if (days < 0) return 'Set a daily amount to project';
    final date = DateTime.now().add(Duration(days: days));
    return '${date.day} ${_mon(date.month)} (~$days days at ₹100/day)';
  }

  void _simulate(Goal goal) {
    var perDay = 100.0;
    final engine = FinanceScope.maybeOf(context);
    final safe = engine?.safeToday ?? 233.0;
    showAppSheet(
      context,
      StatefulBuilder(builder: (context, setSheet) {
        final days =
            GoalSimulationService.daysToFinish(goal.remaining, perDay);
        final finish = days < 0
            ? '—'
            : '${DateTime.now().add(Duration(days: days)).day} ${_mon(DateTime.now().add(Duration(days: days)).month)}';
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(),
            const SizedBox(height: 14),
            Text('Simulate contribution',
                textAlign: TextAlign.center,
                style: AppTextStyles.sectionTitle()),
            Text(goal.name,
                textAlign: TextAlign.center,
                style: AppTextStyles.secondary()),
            const SizedBox(height: 12),
            Text(inr(perDay),
                textAlign: TextAlign.center,
                style: AppTextStyles.moneyMedium()),
            Slider(
              value: perDay,
              min: 10,
              max: 300,
              divisions: 29,
              label: inr(perDay),
              onChanged: (v) => setSheet(() => perDay = v),
            ),
            AppCard(
              color: AppColors.background,
              child: Column(
                children: [
                  _row('Projected completion', finish),
                  _row('Safe spending after',
                      inr((safe - perDay).clamp(0, 1e12))),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text('Deterministic math — no AI prediction.',
                textAlign: TextAlign.center,
                style: AppTextStyles.caption()),
          ],
        );
      }),
    );
  }

  void _edit(Goal goal) {
    final targetCtrl =
        TextEditingController(text: goal.target.toStringAsFixed(0));
    showAppSheet(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          const SizedBox(height: 14),
          Text('Edit ${goal.name}',
              textAlign: TextAlign.center,
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 12),
          TextField(
            controller: targetCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly
            ],
            decoration: const InputDecoration(
                labelText: 'Target amount', prefixText: '₹ '),
          ),
          const SizedBox(height: 14),
          PrimaryButton(
            label: 'Save changes',
            onPressed: () {
              final t = double.tryParse(targetCtrl.text) ?? 0;
              if (t > 0) widget.controller.editTarget(goal.id, t);
              Navigator.of(context).pop();
            },
          ),
        ],
      ),
    );
  }

  Future<void> _delete(Goal goal) async {
    final ok = await ConfirmDialog.ask(
      context,
      title: 'Delete goal?',
      message:
          '"${goal.name}" and its progress will be removed. This can\'t be undone.',
      confirmLabel: 'Delete goal',
      destructive: true,
    );
    if (!ok || !mounted) return;
    await widget.controller.deleteGoalAuthoritative(goal.id);
    if (!mounted) return;
    if (widget.controller.lastError != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(widget.controller.lastError!)));
      return;
    }
    Navigator.of(context).pop();
  }

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: AppTextStyles.secondary()),
            Text(v,
                style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      );

  static String _mon(int m) => const [
        '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
      ][m.clamp(1, 12)];
}
