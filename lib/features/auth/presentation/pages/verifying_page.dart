import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/widgets/states.dart';
import '../auth_controller.dart';
import '../../../shared/models.dart';
import 'verified_page.dart';

/// Transitional state while the controller verifies the code.
/// Routes forward on success, pops back to the OTP screen on failure
/// (the error banner there explains what happened).
class VerifyingPage extends StatefulWidget {
  final AuthFlowController controller;
  const VerifyingPage({super.key, required this.controller});

  @override
  State<VerifyingPage> createState() => _VerifyingPageState();
}

class _VerifyingPageState extends State<VerifyingPage> {
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onAuth);
    // If already resolved (fast demo path), move immediately.
    Future.delayed(const Duration(milliseconds: 1800), _maybeProceed);
  }

  void _onAuth() {
    if (!mounted || _gone) return;
    final s = widget.controller.status;
    if (s == AuthStatus.authenticated ||
        s == AuthStatus.profileIncomplete ||
        s == AuthStatus.ready) {
      _goVerified();
    } else if (s == AuthStatus.otpSent) {
      // Verification failed — back to OTP, which shows the error.
      _gone = true;
      Navigator.of(context).pop();
    }
  }

  void _maybeProceed() {
    if (!mounted || _gone) return;
    final s = widget.controller.status;
    if (s == AuthStatus.authenticated ||
        s == AuthStatus.profileIncomplete ||
        s == AuthStatus.ready) {
      _goVerified();
    }
  }

  void _goVerified() {
    _gone = true;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
          builder: (_) => VerifiedPage(controller: widget.controller)),
    );
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onAuth);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 32),
            child: LoadingState(
              message: 'Verifying your number...',
              subMessage:
                  'Hold on while we confirm your code securely.',
            ),
          ),
        ),
      ),
    );
  }
}
