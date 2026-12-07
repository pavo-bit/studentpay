import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../shared/models.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../goals_controller.dart';
import '../widgets/goal_sheets.dart';
import '../widgets/goal_widgets.dart';
import '../../../../core/data/repository_provider.dart';
import 'create_goal_page.dart';
import 'goal_detail_page.dart';

class GoalsPage extends StatefulWidget {
  const GoalsPage({super.key});

  @override
  State<GoalsPage> createState() => _GoalsPageState();
}

class _GoalsPageState extends State<GoalsPage> {
  late final GoalsController _ctrl;

  @override
  void initState() {
    super.initState();
    // Production/default routes to Supabase when configured, demo mocks
    // otherwise — resolved once in RepositoryProvider, never in widgets.
    _ctrl = GoalsController(repo: RepositoryProvider.goals());
    _ctrl.addListener(() => mounted ? setState(() {}) : null);
    _ctrl.refresh();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final hPad = width < 360 ? 14.0 : 20.0;
    final goals = _ctrl.goals;

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: hPad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Goals',
                          style: AppTextStyles.pageTitle()),
                      Text('Save for what matters.',
                          style: AppTextStyles.secondary()),
                    ],
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: () => _openNewGoal(),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('New Goal',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 44),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (goals.isEmpty)
              AppCard(
                child: Column(
                  children: [
                    const Icon(Icons.savings_outlined,
                        size: 44, color: AppColors.primary),
                    const SizedBox(height: 10),
                    Text('Start saving for something that matters.',
                        textAlign: TextAlign.center,
                        style: AppTextStyles.sectionTitle()),
                    const SizedBox(height: 6),
                    Text(
                        'Create your first savings goal and track your progress step by step.',
                        textAlign: TextAlign.center,
                        style: AppTextStyles.secondary()),
                    const SizedBox(height: 14),
                    PrimaryButton(
                        label: '+ Create Goal',
                        onPressed: () => _openNewGoal()),
                  ],
                ),
              )
            else ...[
              FeaturedGoalCard(
                  goal: _ctrl.featured,
                  onTap: () => _openDetail(_ctrl.featured)),
              const SizedBox(height: 16),
              const SectionHeader(title: 'All Goals'),
              const SizedBox(height: 8),
              ...goals.map((g) =>
                  GoalCard(goal: g, onTap: () => _openDetail(g))),
              const SizedBox(height: 8),
              InsightCard(goal: _ctrl.featured),
              const SizedBox(height: 12),
              Text('Quick Actions',
                  style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 8),
              Row(
                children: [
                  _qa(Icons.add_rounded, 'Add\nSavings', () {
                    _openAddSavings(_ctrl.featured);
                  }),
                  const SizedBox(width: 10),
                  _qa(Icons.analytics_outlined, 'Simulate\nGoal',
                      () {
                    _openSimulate(_ctrl.featured);
                  }),
                  const SizedBox(width: 10),
                  _qa(Icons.edit_outlined, 'Edit\nGoal', () {
                    _openEdit(_ctrl.featured);
                  }),
                  const SizedBox(width: 10),
                  _qa(Icons.calendar_month_outlined, 'View\nPlanner',
                      () {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content: Text(
                                'Planner opens after backend scheduling is connected.')));
                  }),
                ],
              ),
            ],
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _qa(IconData icon, String label, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.divider),
          ),
          child: Column(
            children: [
              Icon(icon, color: AppColors.primary, size: 22),
              const SizedBox(height: 6),
              Text(label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      height: 1.3)),
            ],
          ),
        ),
      ),
    );
  }

  // ---------- Detail ----------

  void _openDetail(Goal goal) {
    Navigator.of(context).push(
      MaterialPageRoute(
          builder: (_) => GoalDetailPage(
              goalId: goal.id, controller: _ctrl)),
    );
  }

  void _openAddSavings(Goal goal) {
    final live = _ctrl.goals.firstWhere((g) => g.id == goal.id,
        orElse: () => goal);
    openContributionSheet(
      context,
      _ctrl,
      live,
      onCompleted: () {
        final done = _ctrl.goals.firstWhere((g) => g.id == goal.id,
            orElse: () => live);
        showGoalCompletion(context, done, () => _openNewGoal());
      },
    );
  }

  void _openSimulate(Goal goal) {
    var perDay = 50.0;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(builder: (context, setSheet) {
        String line(double d) {
          final days = GoalSimulationService.daysToFinish(
              goal.remaining, d);
          return 'At ${inr(d)}/day → ~$days days to finish';
        }

        return Container(
          padding:
              const EdgeInsets.fromLTRB(24, 12, 24, 32),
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
              Text('Goal Simulation',
                  textAlign: TextAlign.center,
                  style: AppTextStyles.sectionTitle()),
              Text('${goal.name} · Target ${inr(goal.target)} · Current ${inr(goal.current)}',
                  textAlign: TextAlign.center,
                  style: AppTextStyles.secondary()),
              const SizedBox(height: 12),
              Text('How much can you save daily?',
                  style: AppTextStyles.cardTitle()),
              Slider(
                value: perDay,
                min: 10,
                max: 200,
                divisions: 19,
                label: inr(perDay),
                onChanged: (v) => setSheet(() => perDay = v),
              ),
              Text(inr(perDay),
                  textAlign: TextAlign.center,
                  style: AppTextStyles.moneyMedium()),
              const SizedBox(height: 10),
              AppCard(
                color: AppColors.background,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(line(perDay),
                        style: AppTextStyles.body()),
                    Text(line(75),
                        style: AppTextStyles.secondary()),
                    Text(line(100),
                        style: AppTextStyles.secondary()),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text('Deterministic math — no AI prediction.',
                  textAlign: TextAlign.center,
                  style: AppTextStyles.caption()),
            ],
          ),
        );
      }),
    );
  }

  void _openNewGoal() {
    Navigator.of(context).push(
      MaterialPageRoute(
          builder: (_) => CreateGoalPage(controller: _ctrl)),
    );
  }

  void _openEdit(Goal goal) {
    final targetCtrl =
        TextEditingController(text: goal.target.toStringAsFixed(0));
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
                        borderRadius: BorderRadius.circular(4)))),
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
                final t =
                    double.tryParse(targetCtrl.text) ?? 0;
                if (t > 0) _ctrl.editTarget(goal.id, t);
                Navigator.of(context).pop();
              },
            ),
          ],
        ),
      ),
    );
  }
}
