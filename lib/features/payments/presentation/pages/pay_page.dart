import 'package:flutter/material.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/widgets/app_card.dart';
import 'add_money_page.dart';
import 'payment_detail_page.dart';
import 'request_money_page.dart';
import 'scan_page.dart';
import 'send_money_page.dart';

/// Pay hub: scan hero, Send / Request / Merchant / Add Money, frequent
/// contacts, and recent activity. Detail flows live in dedicated pages;
/// successful payments sync Home through [FinanceEngine].
class PayPage extends StatelessWidget {
  final ValueChanged<int>? onHistory;
  const PayPage({super.key, this.onHistory});

  void _openDetail(BuildContext context,
      {required String merchant, required double amount}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PaymentDetailPage(
            merchant: merchant, suggestedAmount: amount),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final contacts = MockDirectory.frequent();
    final width = MediaQuery.of(context).size.width;
    final hPad = width < 360 ? 14.0 : 20.0;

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
                      Text('Pay', style: AppTextStyles.pageTitle()),
                      Text('Move money with smarter insights.',
                          style: AppTextStyles.secondary()),
                    ],
                  ),
                ),
                TextButton(
                    onPressed: () => onHistory?.call(2),
                    child: const Text('Payment History',
                        style: TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w700,
                            fontSize: 13))),
              ],
            ),
            const SizedBox(height: 14),
            // Scan & Pay hero
            GestureDetector(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const ScanPage()),
              ),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      AppColors.scanHeroStart,
                      AppColors.scanHeroEnd
                    ],
                  ),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Scan & Pay',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800)),
                          SizedBox(height: 8),
                          Text(
                              'Pay at canteen,\nmess, shops or\nany student merchant.',
                              style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 14,
                                  height: 1.4)),
                          SizedBox(height: 14),
                          _ScanCta(),
                        ],
                      ),
                    ),
                    Container(
                      width: 108,
                      height: 108,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Icon(
                          Icons.qr_code_2_rounded,
                          size: 72,
                          color: AppColors.scanHeroStart),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            // 4 quick actions
            Row(
              children: [
                _payAction(Icons.person_add_alt_rounded,
                    'Send to\nStudent', () {
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const SendMoneyPage()));
                }),
                const SizedBox(width: 10),
                _payAction(
                    Icons.call_received_rounded, 'Request\nMoney', () {
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const RequestMoneyPage()));
                }),
                const SizedBox(width: 10),
                _payAction(Icons.storefront_rounded, 'Pay\nMerchant',
                    () {
                  _openDetail(context,
                      merchant: 'Campus Canteen', amount: 120);
                }),
                const SizedBox(width: 10),
                _payAction(Icons.add_card_rounded, 'Add\nMoney', () {
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const AddMoneyPage()));
                }),
              ],
            ),
            const SizedBox(height: 18),
            SectionHeader(
                title: 'Recent & Frequent',
                actionLabel: 'See All →',
                onAction: () => onHistory?.call(2)),
            const SizedBox(height: 10),
            SizedBox(
              height: 86,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: contacts.length,
                separatorBuilder: (a, b) =>
                    const SizedBox(width: 14),
                itemBuilder: (_, i) {
                  final c = contacts[i];
                  return GestureDetector(
                    onTap: () => _openDetail(context,
                        merchant: c.name,
                        amount: c.name == 'Mess' ? 480 : 120),
                    child: Column(
                      children: [
                        CircleAvatar(
                          radius: 28,
                          backgroundColor:
                              AppColors.primarySoft,
                          child: Text(c.initials,
                              style: const TextStyle(
                                  color: AppColors.primary,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 18)),
                        ),
                        const SizedBox(height: 6),
                        Text(c.name,
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600)),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
            AppCard(
              onTap: () => _openDetail(context,
                  merchant: 'Campus Canteen', amount: 120),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: const BoxDecoration(
                      color: AppColors.primarySoft,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.bolt_rounded,
                        color: AppColors.primary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment:
                          CrossAxisAlignment.start,
                      children: [
                        Text('Smart payment preview',
                            style: AppTextStyles.cardTitle()),
                        Text(
                            'See impact before you pay — balance, safe-to-spend and runway.',
                            style: AppTextStyles.secondary()),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded,
                      color: AppColors.caption),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _payAction(IconData icon, String label, VoidCallback onTap) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.divider),
          ),
          child: Column(
            children: [
              Icon(icon, color: AppColors.primary, size: 26),
              const SizedBox(height: 8),
              Text(label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      height: 1.3)),
            ],
          ),
        ),
      ),
    );
  }
}

class _ScanCta extends StatelessWidget {
  const _ScanCta();
  @override
  Widget build(BuildContext context) {
    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
      ),
      child: const Text('Scan QR →',
          style: TextStyle(
              color: AppColors.scanHeroStart,
              fontWeight: FontWeight.w800)),
    );
  }
}
