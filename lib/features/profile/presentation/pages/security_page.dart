import 'package:flutter/material.dart';

import '../../../../app/auth_scope.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/widgets/app_card.dart';

/// Security posture: real states only. Biometric lock is not implemented
/// in this build, so it is labeled Coming soon — never faked.
/// Payment confirmation is architecture-locked ON.
class SecurityPage extends StatelessWidget {
  const SecurityPage({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = AuthScope.maybeOf(context);
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Security', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              AppCard(
                child: Column(
                  children: [
                    _kv('Authentication',
                        auth == null ? 'Signed out' : 'Phone verified ✓'),
                    _kv('Active sessions', 'This device'),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              AppCard(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Biometric app lock',
                              style: TextStyle(
                                  fontWeight: FontWeight.w700)),
                          Text('Fingerprint on open',
                              style: TextStyle(
                                  color: AppColors.secondaryText,
                                  fontSize: 13)),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text('Coming soon',
                          style: AppTextStyles.caption()),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              AppCard(
                padding: const EdgeInsets.all(14),
                child: const Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Payment confirmation',
                              style: TextStyle(
                                  fontWeight: FontWeight.w700)),
                          Text(
                              'Every payment confirms before money moves',
                              style: TextStyle(
                                  color: AppColors.secondaryText,
                                  fontSize: 13)),
                        ],
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('ON',
                            style: TextStyle(
                                color: AppColors.success,
                                fontWeight: FontWeight.w800)),
                        SizedBox(width: 6),
                        Icon(Icons.lock_outline_rounded,
                            size: 16,
                            color: AppColors.caption),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('How you\u2019re protected',
                        style: AppTextStyles.cardTitle()),
                    const SizedBox(height: 4),
                    Text(
                        'Your data is scoped to your sign-in by server policies. Profile screens can never change balances, transactions, or payment status.',
                        style: AppTextStyles.secondary()),
                  ],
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
