import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/states.dart';
import '../../../navigation/presentation/app_shell.dart';
import '../auth_controller.dart';
import 'profile_page.dart';

/// Success checkpoint. Continue routes by onboarding state:
/// returning students with complete data go straight Home,
/// everyone else continues to Student Profile.
class VerifiedPage extends StatelessWidget {
  final AuthFlowController controller;
  const VerifiedPage({super.key, required this.controller});

  void _continue(BuildContext context) {
    if (controller.hasLocalProfile && controller.hasLocalFinancial) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AppShell()),
        (_) => false,
      );
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
            builder: (_) => ProfilePage(controller: controller)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SuccessState(
                title: 'Phone verified',
                message:
                    'You\'re verified. Let\'s set up your student profile.',
              ),
              const SizedBox(height: 32),
              PrimaryButton(
                label: 'Continue',
                onPressed: () => _continue(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
