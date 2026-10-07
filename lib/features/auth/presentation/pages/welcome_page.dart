import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../app/theme/studentpe_logo.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/widgets/buttons.dart';
import 'phone_page.dart';

class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFEDEBFF), AppColors.background, Colors.white],
          ),
        ),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 28),
                const StudentpeLogo(markSize: 46),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: AppColors.divider),
                    boxShadow: [
                      BoxShadow(
                          color: AppColors.primary.withValues(alpha: 0.08),
                          blurRadius: 30,
                          offset: const Offset(0, 16)),
                    ],
                  ),
                  child: Column(
                    children: [
                      const StudentpeMark(size: 84),
                      const SizedBox(height: 20),
                      Text('Your money.\nYour decisions. Smarter.',
                          textAlign: TextAlign.center,
                          style: AppTextStyles.display()),
                      const SizedBox(height: 12),
                      Text(
                          'Pay, understand your spending, and build better financial habits.',
                          textAlign: TextAlign.center,
                          style: AppTextStyles.secondary()),
                      const SizedBox(height: 12),
                      Text(
                          AppBrand.tagline,
                          textAlign: TextAlign.center,
                          style: AppTextStyles.caption()),
                      const SizedBox(height: 4),
                      Text(
                          'A smarter financial companion built for students.',
                          textAlign: TextAlign.center,
                          style: AppTextStyles.caption()),
                    ],
                  ),
                ),
                const Spacer(),
                PrimaryButton(
                  label: 'Get Started',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const PhonePage()),
                  ),
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const PhonePage()),
                  ),
                  child: const Text.rich(
                    TextSpan(
                      text: 'Already have an account? ',
                      style: TextStyle(color: AppColors.secondaryText),
                      children: [
                        TextSpan(
                            text: 'Sign in',
                            style: TextStyle(
                                color: AppColors.primary,
                                fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
