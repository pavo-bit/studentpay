import 'package:flutter/material.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../agent/presentation/pages/agent_page.dart';

/// Financial Wellness — component scores with helpers/improvers + disclaimer.
class WellnessPage extends StatelessWidget {
  const WellnessPage({super.key});

  @override
  Widget build(BuildContext context) {
    final engine = FinanceScope.maybeOf(context);
    final snap =
        engine?.snapshot ?? const MockFinancialRepository().snapshot();

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title:
            Text('Financial Wellness', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Center(
                child: Text('${snap.wellnessScore} / 100',
                    style: AppTextStyles.moneyLarge()),
              ),
              Center(
                child: Text(_grade(snap.wellnessScore),
                    style: AppTextStyles.sectionTitle()),
              ),
              const SizedBox(height: 4),
              Center(
                child: Text(
                  'A financial wellness indicator, not a credit score.',
                  style: AppTextStyles.caption()),
              ),
              const SizedBox(height: 16),
              AppCard(
                child: Column(
                  children: [
                    _bar('Budget adherence', snap.budgetScore),
                    _bar('Savings progress', snap.savingsScore),
                    _bar('Financial buffer', snap.bufferScore),
                    _bar('Dues settled', snap.stabilityScore),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              AppCard(
                color: AppColors.successBg,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('What\u2019s helping',
                        style: AppTextStyles.cardTitle()),
                    const SizedBox(height: 6),
                    const Text('✓ Spending within budget'),
                    const Text('✓ Consistent saving'),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              AppCard(
                color: AppColors.warningBg,
                border: Border.all(color: AppColors.warningBorder),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('What could improve',
                        style: AppTextStyles.cardTitle()),
                    const SizedBox(height: 6),
                    const Text('• Weekend spending'),
                    const Text('• Food delivery'),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              PrimaryButton(
                label: 'Improve my score',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const AgentPage(
                      initialPrompt:
                          'How can I improve my financial wellness score?',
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

  String _grade(int s) {
    if (s >= 80) return 'Excellent';
    if (s >= 60) return 'Good';
    if (s >= 40) return 'Fair';
    return 'Needs attention';
  }

  Widget _bar(String label, int v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
              width: 130,
              child: Text(label, style: AppTextStyles.secondary())),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: v / 100,
                minHeight: 8,
                backgroundColor: AppColors.surfaceVariant,
                color: AppColors.primary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
              width: 30,
              child: Text('$v',
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontWeight: FontWeight.w700))),
        ],
      ),
    );
  }
}
