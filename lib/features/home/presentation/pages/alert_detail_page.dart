import 'package:flutter/material.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../agent/presentation/pages/agent_page.dart';

/// Alert Details — heavy-spending diagnosis with impact + Agent handoff.
class AlertDetailPage extends StatelessWidget {
  const AlertDetailPage({super.key});

  @override
  Widget build(BuildContext context) {
    final engine = FinanceScope.maybeOf(context);
    final snap =
        engine?.snapshot ?? const MockFinancialRepository().snapshot();
    final today = snap.heavySpentToday;
    final normal = today / (snap.heavyMultiplier <= 0 ? 1 : snap.heavyMultiplier);
    final diff = (today - normal).clamp(0, 1e12);

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Heavy Spending', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              AppCard(
                color: AppColors.warningBg,
                border: Border.all(color: AppColors.warningBorder),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Heavy spending detected',
                        style: AppTextStyles.cardTitle()),
                    const SizedBox(height: 8),
                    _kv('Today\u2019s spending', inr(today)),
                    _kv('Normal spending', inr(normal)),
                    _kv('Difference', '+ ${inr(diff)}'),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text('Breakdown', style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 8),
              AppCard(
                child: Column(
                  children: [
                    _kv('Food', inr(450)),
                    _kv('Shopping', inr(250)),
                    _kv('Transport', inr(150)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text('Impact', style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 8),
              AppCard(
                child: Column(
                  children: [
                    _kv('Safe spending remaining',
                        inr(snap.safeToSpendToday)),
                    _kv('Projected run-out', snap.projectedRunOutLabel),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              PrimaryButton(
                label: 'Understand this',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const AgentPage(
                      initialPrompt: 'Why am I running out of money faster?',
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
