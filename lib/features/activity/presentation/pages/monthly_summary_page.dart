import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../agent/presentation/pages/agent_page.dart';
import '../../../shared/models.dart';

/// Monthly summary: income / spent / saved / remaining + category
/// breakdown + period comparison + Agent handoff.
///
/// Category shares derive from [transactions] when provided (Activity
/// passes its loaded timeline); otherwise the reference illustration
/// renders. Income/saved come from the engine — never hardcoded per user.
class MonthlySummaryPage extends StatelessWidget {
  final List<ActivityTxn> transactions;
  const MonthlySummaryPage({super.key, this.transactions = const []});

  @override
  Widget build(BuildContext context) {
    final engine = FinanceScope.maybeOf(context);
    final spent = engine?.monthSpent ?? 7750;
    final received = engine?.monthReceived ?? 12000.0;
    final saved = engine?.savedThisMonth ?? 0.0;
    final remaining = (received - spent).clamp(0, 1e12);

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title:
            Text('October Summary', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                      child: _tile('Income', inr(received),
                          AppColors.success)),
                  const SizedBox(width: 10),
                  Expanded(
                      child: _tile(
                          'Spent', inr(spent), AppColors.ink)),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                      child: _tile('Saved', inr(saved),
                          AppColors.primary)),
                  const SizedBox(width: 10),
                  Expanded(
                      child: _tile('Remaining', inr(remaining),
                          AppColors.warning)),
                ],
              ),
              const SizedBox(height: 16),
              Text('Categories', style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 8),
              AppCard(
                child: Column(
                  children: [
                    for (final bar in _categoryBars())
                      _bar(bar.$1, bar.$2, bar.$3),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              AppCard(
                color: AppColors.background,
                child: Column(
                  children: [
                    Text('Spending ↑ 8% vs last month',
                        style: AppTextStyles.cardTitle()),
                    const SizedBox(height: 4),
                    Text('Food ↑ 15% · Transport ↓ 4%',
                        style: AppTextStyles.secondary()),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              PrimaryButton(
                label: 'Ask Agent about this month',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const AgentPage(
                      initialPrompt:
                          'Summarize my spending this month. Where did I overspend?',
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

  /// Category shares from real timeline data; reference illustration when
  /// no transactions are available (demo first-run, tests).
  List<(String, double, String)> _categoryBars() {
    const order = ['Food', 'Transport', 'Shopping', 'Utilities', 'Other'];
    final debits = transactions.where((t) => !t.isCredit).toList();
    if (debits.isEmpty) {
      return const [
        ('Food', 0.42, '+15%'),
        ('Transport', 0.18, '−4%'),
        ('Shopping', 0.22, '+8%'),
        ('Utilities', 0.10, '−2%'),
        ('Other', 0.08, '+1%'),
      ];
    }
    final total =
        debits.fold<double>(0, (s, t) => s + t.amount.abs());
    if (total <= 0) {
      return [for (final c in order) (c, 0.0, '—')];
    }
    final byCat = <String, double>{};
    for (final t in debits) {
      final key = order.contains(t.category) ? t.category : 'Other';
      byCat[key] = (byCat[key] ?? 0) + t.amount.abs();
    }
    return [
      for (final c in order)
        (
          c,
          ((byCat[c] ?? 0) / total).clamp(0.0, 1.0),
          inr(byCat[c] ?? 0)
        ),
    ];
  }

  Widget _tile(String label, String value, Color color) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(), style: AppTextStyles.caption()),
          const SizedBox(height: 4),
          Text(value,
              style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 20,
                  color: color)),
        ],
      ),
    );
  }

  Widget _bar(String label, double frac, String delta) {
    final up = delta.startsWith('+');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
              width: 90,
              child: Text(label, style: AppTextStyles.secondary())),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: frac,
                minHeight: 8,
                backgroundColor: AppColors.surfaceVariant,
                color: AppColors.primary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 52,
            child: Text(delta,
                textAlign: TextAlign.right,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: up ? AppColors.critical : AppColors.success)),
          ),
        ],
      ),
    );
  }
}
