import 'dart:async';
import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/otp_input.dart';
import '../../../../core/widgets/states.dart';
import '../auth_controller.dart';
import 'verifying_page.dart';
import '../../../shared/models.dart';

class OtpPage extends StatefulWidget {
  final AuthFlowController controller;
  final String phone;
  const OtpPage({super.key, required this.controller, required this.phone});

  @override
  State<OtpPage> createState() => _OtpPageState();
}

class _OtpPageState extends State<OtpPage> {
  String _code = '';
  bool _verifying = false;
  bool _hasError = false;
  String? _banner;
  int _secondsLeft = AppConstants.otpResendSeconds;
  Timer? _timer;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _startTimer();
    widget.controller.addListener(_onAuth);
  }

  void _onAuth() {
    if (!mounted) return;
    final c = widget.controller;
    final s = c.status;
    if (s == AuthStatus.verifyingOtp) {
      setState(() => _verifying = true);
      if (!_navigated) {
        _navigated = true;
        Navigator.of(context).push(
          MaterialPageRoute(
              builder: (_) =>
                  VerifyingPage(controller: widget.controller)),
        );
        Future.delayed(const Duration(milliseconds: 100), () {
          if (!mounted) return;
          setState(() => _verifying = false);
          _navigated = false;
        });
      }
    } else if (s == AuthStatus.otpSent && c.errorMessage != null) {
      setState(() {
        _hasError = true;
        _banner = c.errorMessage;
        _verifying = false;
      });
    }
  }

  void _startTimer() {
    _timer?.cancel();
    setState(() => _secondsLeft = AppConstants.otpResendSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_secondsLeft <= 1) {
        t.cancel();
        if (mounted) setState(() => _secondsLeft = 0);
      } else {
        if (mounted) setState(() => _secondsLeft--);
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onAuth);
    _timer?.cancel();
    super.dispose();
  }

  String get _mmss =>
      '00:${_secondsLeft.toString().padLeft(2, '0')}';

  int get _otpLen => widget.controller.otpLength;

  Future<void> _verify() async {
    if (_code.length != _otpLen) {
      setState(() {
        _hasError = true;
        _banner = 'Enter the $_otpLen-digit code';
      });
      return;
    }
    setState(() {
      _hasError = false;
      _banner = null;
    });
    await widget.controller.verify(_code);
  }

  @override
  Widget build(BuildContext context) {
    final canResend = _secondsLeft == 0;
    final emailMode = widget.controller.usesEmailOtp;
    final masked = widget.controller.maskedPhone.isNotEmpty
        ? widget.controller.maskedPhone
        : AppConstants.maskPhone(widget.phone);
    return Scaffold(
      appBar: AppBar(leading: const BackButton(color: AppColors.ink)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                  emailMode ? 'Verify your email' : 'Verify your number',
                  style: AppTextStyles.pageTitle()),
              const SizedBox(height: 8),
              Text(
                  emailMode
                      ? 'Enter the verification code sent to your email.'
                      : 'Enter the verification code sent to your phone.',
                  style: AppTextStyles.secondary()),
              const SizedBox(height: 4),
              Text(masked,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 28),
              if (_banner != null) ...[
                ErrorBanner(message: _banner!),
                const SizedBox(height: 16),
              ],
              OtpInput(
                length: _otpLen,
                hasError: _hasError,
                onChanged: (v) {
                  setState(() {
                    _code = v;
                    if (v.length == _otpLen) {
                      _hasError = false;
                    }
                  });
                },
                onCompleted: (_) {},
              ),
              const SizedBox(height: 20),
              Center(
                child: canResend
                    ? TextButton(
                        onPressed: () async {
                          final messenger =
                              ScaffoldMessenger.of(context);
                          final ok =
                              await widget.controller.resend();
                          if (!mounted) return;
                          if (ok) {
                            _startTimer();
                            setState(() {
                              _banner = null;
                              _hasError = false;
                            });
                            messenger.showSnackBar(
                              const SnackBar(
                                  content:
                                      Text('Code resent successfully')),
                            );
                          } else {
                            setState(() => _banner = widget
                                .controller.errorMessage);
                          }
                        },
                        child: const Text('Resend code',
                            style: TextStyle(
                                color: AppColors.primary,
                                fontWeight: FontWeight.w700)),
                      )
                    : Text('Resend code in $_mmss',
                        style: AppTextStyles.secondary()),
              ),
              const SizedBox(height: 16),
              PrimaryButton(
                label: 'Verify',
                loading: _verifying,
                loadingLabel: 'Verifying...',
                onPressed: _code.length == _otpLen ? _verify : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
