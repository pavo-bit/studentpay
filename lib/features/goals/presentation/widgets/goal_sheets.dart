import 'package:flutter/material.dart';
import '../../../shared/models.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../../core/widgets/states.dart';
import '../goals_controller.dart';

/// Shared contribution bottom sheet: amount → engine impact preview →
/// confirm → engine + controller sync → completion state on finish.
Future<void> openContributionSheet(
  BuildContext context,
  GoalsController ctrl,
  Goal goal, {
  VoidCallback? onCompleted,
}) async {
  final amountCtrl = TextEditingController(text: '500');
  await showAppSheet(
    context,
    StatefulBuilder(builder: (context, setSheet) {
      final amt = parseAmount(amountCtrl.text);
      final engine = FinanceScope.maybeOf(context);
      final safe = engine?.safeToday ?? 233.0;
      final afterSafe = (safe - amt).clamp(0, 1e12);
      final remaining = (goal.target - goal.current - amt).clamp(0, 1e12);
      final completes = remaining <= 0 && amt > 0;

      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          const SizedBox(height: 14),
          Text('Add to ${goal.name}',
              textAlign: TextAlign.center,
              style: AppTextStyles.sectionTitle()),
          Text('Current ${inr(goal.current)} of ${inr(goal.target)}',
              textAlign: TextAlign.center,
              style: AppTextStyles.secondary()),
          const SizedBox(height: 12),
          AmountInput(
            controller: amountCtrl,
            onChanged: (_) => setSheet(() {}),
          ),
          const SizedBox(height: 12),
          AppCard(
            color: AppColors.background,
            child: Column(
              children: [
                _kv('New balance', inr(goal.current + amt)),
                _kv('Remaining', inr(remaining)),
                _kv('Safe budget',
                    '${inr(safe)} → ${inr(afterSafe)}'),
                if (completes)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('🎉 This completes your goal!',
                        style: TextStyle(
                            color: AppColors.success,
                            fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          PrimaryButton(
            label: 'Add ${inr(amt)}',
            onPressed: amt <= 0
                ? null
                : () async {
                    // Authoritative path first: backend validates ownership
                    // + amount and advances the goal atomically. The engine
                    // mirrors the movement only after confirmation — never
                    // faked while offline.
                    if (ctrl.isBackend) {
                      await ctrl.addSavingsAuthoritative(goal.id, amt);
                      if (!context.mounted) return;
                      if (ctrl.lastError != null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(ctrl.lastError!)));
                        return;
                      }
                      engine?.recordGoalContribution(amount: amt);
                    } else {
                      engine?.recordGoalContribution(amount: amt);
                      await ctrl.addSavings(goal.id, amt);
                    }
                    if (!context.mounted) return;
                    Navigator.of(context).pop();
                    ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                            content: Text(
                                '${inr(amt)} added to ${goal.name} ✓')));
                    if (completes) {
                      onCompleted?.call();
                    }
                  },
          ),
        ],
      );
    }),
  );
  amountCtrl.dispose();
}

/// Completion celebration: keep active vs create new.
Future<void> showGoalCompletion(
    BuildContext context, Goal goal, VoidCallback onCreateNew) {
  return showAppSheet(
    context,
    Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SheetHandle(),
        const SizedBox(height: 12),
        SuccessState(
          title: 'Goal completed 🎉',
          message: '${goal.name}\n${inr(goal.target)} / ${inr(goal.target)}',
        ),
        const SizedBox(height: 20),
        PrimaryButton(
          label: 'Create new goal',
          onPressed: () {
            Navigator.of(context).pop();
            onCreateNew();
          },
        ),
        const SizedBox(height: 10),
        SecondaryButton(
          label: 'Keep goal active',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}

Widget _kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(k, style: AppTextStyles.secondary()),
          Text(v, style: const TextStyle(fontWeight: FontWeight.w800)),
        ],
      ),
    );
