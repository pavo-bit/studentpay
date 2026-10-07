import 'package:flutter/material.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../app/theme/studentpe_logo.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/widgets/app_card.dart';

/// App version, single-sourced. Keep in sync with pubspec `version:`.
abstract final class AppVersion {
  static const version = '1.0.0';
  static const build = '1';
  static String get label => 'v$version ($build)';
}

class HelpAboutPage extends StatelessWidget {
  const HelpAboutPage({super.key});

  static const _faqs = [
    ('How do payments work?',
        'Payments move inside your Studentpe prototype ledger. Every payment shows its impact on safe-to-spend before you confirm. All payments are simulated for learning — no real money moves.'),
    ('How does safe-to-spend work?',
        'Safe-to-spend = (balance − upcoming commitments − savings reserve) ÷ remaining days, adjusted for your pace.'),
    ('How do goals work?',
        'Set a target and contribute. Progress, projections and safe-budget impact are calculated deterministically.'),
    ('How does splitting work?',
        'Create a shared expense, assign each person\u2019s share, and track who has settled. Shares must add up to the total.'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title:
            Text('Help & About', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              const Center(
                child: StudentpeLogoCompact(
                    markSize: 64, showTagline: true),
              ),
              const SizedBox(height: 8),
              Text('A smarter financial companion built for students.',
                  textAlign: TextAlign.center,
                  style: AppTextStyles.secondary()),
              const SizedBox(height: 8),
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.primarySoft,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    AppBrand.simulatedLabel,
                    style: TextStyle(
                      color: AppColors.primaryDark,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text('Help & Support',
                  style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 8),
              ..._faqs.map((f) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: AppCard(
                      child: Column(
                        crossAxisAlignment:
                            CrossAxisAlignment.start,
                        children: [
                          Text(f.$1,
                              style: AppTextStyles.cardTitle()),
                          const SizedBox(height: 4),
                          Text(f.$2,
                              style: AppTextStyles.secondary()),
                        ],
                      ),
                    ),
                  )),
              AppCard(
                child: Column(
                  children: [
                    _kv('Contact support', AppBrand.supportEmail),
                    _kv('Report a problem', 'In-app → Help'),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text('About ${AppBrand.name}',
                  style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 8),
              AppCard(
                child: Column(
                  children: [
                    _kv('Version', AppVersion.label),
                    _kv('Terms & Conditions', 'In-app →'),
                    _kv('Privacy Policy', 'In-app →'),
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
            Text(v, style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      );
}
