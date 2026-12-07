import 'package:flutter/material.dart';
import '../../../shared/models.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';

class BalanceCard extends StatelessWidget {
  final FinancialSnapshot snap;
  final VoidCallback? onAddMoney;
  final VoidCallback? onViewDetails;
  const BalanceCard(
      {super.key, required this.snap, this.onAddMoney, this.onViewDetails});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.balanceStart, AppColors.balanceEnd],
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.28),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Available Balance',
              style: TextStyle(color: Colors.white70, fontSize: 13)),
          const SizedBox(height: 6),
          Text(inr(snap.availableBalance),
              style: AppTextStyles.moneyLarge(color: Colors.white)),
          const SizedBox(height: 10),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
                '↑ ${snap.balanceDeltaPct.toStringAsFixed(0)}% vs last week',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: onAddMoney,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppColors.primaryDark,
                    minimumSize: const Size(0, 44),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    elevation: 0,
                  ),
                  child: const Text('Add Money',
                      style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton(
                  onPressed: onViewDetails,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white54),
                    minimumSize: const Size(0, 44),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: const Text('View Details',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class QuickActionsRow extends StatelessWidget {
  final ValueChanged<String>? onTap;
  const QuickActionsRow({super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    final items = [
      (Icons.arrow_upward_rounded, 'Pay'),
      (Icons.swap_horiz_rounded, 'Send'),
      (Icons.call_received_rounded, 'Request'),
      (Icons.call_split_rounded, 'Split'),
      (Icons.qr_code_scanner_rounded, 'Scan'),
    ];
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: items.map((e) {
        return GestureDetector(
          onTap: () => onTap?.call(e.$2),
          child: Column(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.divider),
                ),
                child: Icon(e.$1,
                    color: AppColors.primary, size: 24),
              ),
              const SizedBox(height: 6),
              Text(e.$2,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink)),
            ],
          ),
        );
      }).toList(),
    );
  }
}

class SafeSpendCard extends StatelessWidget {
  final FinancialSnapshot snap;
  final VoidCallback? onTap;
  const SafeSpendCard({super.key, required this.snap, this.onTap});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onTap,
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(
              color: AppColors.successBg,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.shield_outlined,
                color: AppColors.success, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Safe to Spend Today',
                    style: AppTextStyles.secondary()),
                Text(inr(snap.safeToSpendToday),
                    style: AppTextStyles.moneyMedium()),
                Text('Based on your budget and commitments',
                    style: AppTextStyles.caption()),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded,
              color: AppColors.caption),
        ],
      ),
    );
  }
}

class RunOutCard extends StatelessWidget {
  final FinancialSnapshot snap;
  final VoidCallback? onTap;
  const RunOutCard({super.key, required this.snap, this.onTap});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onTap,
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.warningBg,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(Icons.calendar_month_rounded,
                color: AppColors.warning, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Projected Run-out',
                    style: AppTextStyles.secondary()),
                Text(snap.projectedRunOutLabel,
                    style: AppTextStyles.moneyMedium()),
                Text(snap.projectedRunOutSub,
                    style: AppTextStyles.caption()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class WarningCard extends StatelessWidget {
  final FinancialSnapshot snap;
  final VoidCallback? onTap;
  const WarningCard({super.key, required this.snap, this.onTap});

  @override
  Widget build(BuildContext context) {
    if (!snap.heavySpending) return const SizedBox.shrink();
    return AppCard(
      color: AppColors.warningBg,
      border: Border.all(color: AppColors.warningBorder),
      onTap: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded,
              color: AppColors.warning, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Heavy Spending Detected',
                    style: AppTextStyles.cardTitle()),
                const SizedBox(height: 4),
                Text(
                    'You\'ve spent ${inr(snap.heavySpentToday)} today, which is ${snap.heavyMultiplier}× your normal daily spending.',
                    style: AppTextStyles.body()),
                const SizedBox(height: 8),
                const Text('See what changed →',
                    style: TextStyle(
                        color: AppColors.warning,
                        fontWeight: FontWeight.w700,
                        fontSize: 13)),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded,
              color: AppColors.warning),
        ],
      ),
    );
  }
}

class WellnessCard extends StatelessWidget {
  final FinancialSnapshot snap;
  final VoidCallback? onTap;
  const WellnessCard({super.key, required this.snap, this.onTap});

  Widget _bar(String label, int v) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
              width: 70,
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
              width: 28,
              child: Text('$v',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 13))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Financial Wellness',
                  style: AppTextStyles.cardTitle(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text('${snap.wellnessScore} / 100',
                  style: const TextStyle(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w800,
                      fontSize: 15)),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: snap.wellnessScore / 100,
              minHeight: 10,
              backgroundColor: AppColors.surfaceVariant,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(height: 10),
          _bar('Budget', snap.budgetScore),
          _bar('Savings', snap.savingsScore),
          _bar('Stability', snap.stabilityScore),
          _bar('Buffer', snap.bufferScore),
          const SizedBox(height: 6),
          Text('An awareness metric — not a credit score.',
              style: AppTextStyles.caption()),
        ],
      ),
    );
  }
}

class ActivityTile extends StatelessWidget {
  final Txn txn;
  const ActivityTile({super.key, required this.txn});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: AppColors.primarySoft,
            child: Text(txn.avatarLabel,
                style: const TextStyle(
                    color: AppColors.primary,
                    fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(txn.title,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 14)),
                Text(txn.subtitle,
                    style: AppTextStyles.caption()),
              ],
            ),
          ),
          Text(
            '${txn.isCredit ? '+' : '−'} ${inr(txn.amount.abs())}',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 14,
              color: txn.isCredit
                  ? AppColors.success
                  : AppColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}

