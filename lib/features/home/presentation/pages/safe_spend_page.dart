import 'package:flutter/material.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../agent/presentation/pages/agent_page.dart';

/// Safe-to-Spend Details — breakdown + contextual Agent handoff.
/// The amount is read from the engine at build time, never hardcoded.
class SafeSpendPage extends StatelessWidget {
  const SafeSpendPage({super.key});

  @override
  Widget build(BuildContext context) {
    final engine = FinanceScope.maybeOf(context);
    final safe =
        engine?.safeToday ?? const MockFinancialRepository().snapshot().safeToSpendToday;
    final balance = engine?.balance ?? 4250;
    final spent = engine?.spentToday ?? 85;
    final remaining = (safe - spent).clamp(0, 1e12);
    final prompt =
        'Why is my safe-to-spend amount ${inr(safe)}?';

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Safe to Spend', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Text('Safe to spend today', style: AppTextStyles.secondary()),
              Text(inr(safe), style: AppTextStyles.moneyLarge()),
              const SizedBox(height: 16),
              AppCard(
                child: Column(
                  children: [
                    _kv('Today\u2019s spending', inr(spent)),
                    _kv('Remaining', inr(remaining)),
                    const Divider(height: 24),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text('Based on:',
                          style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(height: 6),
                    _kv('Current balance', inr(balance)),
                    _kv('Upcoming commitments', inr(4000)),
                    _kv('Savings reserve', inr(1000)),
                    _kv('Remaining days', '${_daysLeft()} days'),
                    _kv('Spending pace',
                        engine == null ? 'Normal' : engine.mood),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SecondaryButton(
                label: 'View breakdown',
                onPressed: () => showModalBottomSheet(
                  context: context,
                  backgroundColor: Colors.transparent,
                  builder: (_) => Container(
                    padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.vertical(
                          top: Radius.circular(28)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Center(
                            child: SizedBox(width: 44, height: 5)),
                        Text('How this is calculated',
                            style: AppTextStyles.sectionTitle()),
                        const SizedBox(height: 8),
                        Text(
                          'Safe-to-spend = (balance − upcoming commitments − savings reserve) ÷ remaining days, adjusted for your recent pace. It updates after every payment.',
                          style: AppTextStyles.body(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              PrimaryButton(
                label: 'Ask Agent',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                      builder: (_) =>
                          AgentPage(initialPrompt: prompt)),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  int _daysLeft() {
    final now = DateTime.now();
    final end = DateTime(now.year, now.month + 1, 0);
    return end.difference(now).inDays + 1;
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
