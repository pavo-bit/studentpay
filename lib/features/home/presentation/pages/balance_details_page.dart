import 'package:flutter/material.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../activity/presentation/pages/activity_page.dart';

/// Balance Details — full breakdown behind the Home balance card.
class BalanceDetailsPage extends StatelessWidget {
  const BalanceDetailsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final engine = FinanceScope.maybeOf(context);
    final engineBalance =
        engine?.balance ?? const MockFinancialRepository().snapshot().availableBalance;
    final moneyIn = engine?.monthReceived ?? 8500;
    final moneyOut = engine?.monthSpent ?? 4250;
    const commitments = 4000.0;
    const savingsReserve = 1000.0;
    final spendable =
        (engineBalance - commitments - savingsReserve).clamp(0, 1e12);

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Balance Details', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Text('Available balance', style: AppTextStyles.secondary()),
              Text(inr(engineBalance), style: AppTextStyles.moneyLarge()),
              Text('+12% vs last week', style: AppTextStyles.caption()),
              const SizedBox(height: 16),
              AppCard(
                child: Column(
                  children: [
                    _kv('Money in', '+ ${inr(moneyIn)}', AppColors.success),
                    _kv('Money out', '− ${inr(moneyOut)}', AppColors.ink),
                    const Divider(height: 24),
                    _kv('Upcoming commitments', inr(commitments),
                        AppColors.ink),
                    _kv('Savings reserve', inr(savingsReserve),
                        AppColors.ink),
                    const Divider(height: 24),
                    _kv('Available spending amount', inr(spendable),
                        AppColors.primaryDark),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              PrimaryButton(
                label: 'View transactions',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const ActivityPage()),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _kv(String k, String v, Color c) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(k, style: AppTextStyles.secondary()),
            Text(v,
                style: TextStyle(fontWeight: FontWeight.w800, color: c)),
          ],
        ),
      );
}
