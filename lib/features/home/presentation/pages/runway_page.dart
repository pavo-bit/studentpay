import 'package:flutter/material.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../agent/presentation/pages/agent_page.dart';

/// Runway Details — projected run-out with pace comparison.
class RunwayPage extends StatelessWidget {
  const RunwayPage({super.key});

  @override
  Widget build(BuildContext context) {
    final engine = FinanceScope.maybeOf(context);
    final snap =
        engine?.snapshot ?? const MockFinancialRepository().snapshot();
    final pace = engine?.spentToday ?? snap.heavySpentToday;
    final safePace = engine?.safePacePerDay ?? 150;
    final days = snap.projectedRunOutSub;

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Projected Run-out', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Text('Projected run-out', style: AppTextStyles.secondary()),
              Text(snap.projectedRunOutLabel,
                  style: AppTextStyles.moneyLarge()),
              Text(days, style: AppTextStyles.caption()),
              const SizedBox(height: 16),
              // Simple runway bar: elapsed vs remaining in month.
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Month runway', style: AppTextStyles.cardTitle()),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: _elapsedFraction(),
                        minHeight: 12,
                        backgroundColor: AppColors.successBg,
                        color: AppColors.warning,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text('Elapsed vs remaining this month',
                        style: AppTextStyles.caption()),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              AppCard(
                child: Column(
                  children: [
                    _kv('Current pace', '${inr(pace)}/day'),
                    _kv('Safe pace', '${inr(safePace)}/day'),
                    _kv('Next allowance', '1 Nov'),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              PrimaryButton(
                label: 'How can I extend this?',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const AgentPage(
                      initialPrompt:
                          'How can I extend my runway before my next allowance?',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  double _elapsedFraction() {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, 1);
    final end = DateTime(now.year, now.month + 1, 0);
    final total = end.difference(start).inDays + 1;
    final elapsed = now.difference(start).inDays + 1;
    return (elapsed / total).clamp(0.0, 1.0);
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
}
