import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../shared/models.dart';
import '../../../../app/auth_scope.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/utils/validators.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/states.dart';
import '../auth_controller.dart';
import 'otp_page.dart';

class PhonePage extends StatefulWidget {
  final AuthFlowController? controller;
  const PhonePage({super.key, this.controller});

  @override
  State<PhonePage> createState() => _PhonePageState();
}

class _PhonePageState extends State<PhonePage> {
  late final AuthFlowController _auth;
  final _phoneCtrl = TextEditingController();
  String? _error;
  bool _sending = false;
  String? _banner;

  @override
  void initState() {
    super.initState();
    // Non-subscribing read: initState must not call dependOnInheritedWidgetOfExactType.
    _auth = widget.controller ??
        context.getInheritedWidgetOfExactType<AuthScope>()?.notifier ??
        AuthFlowController();
    _auth.addListener(_onAuth);
  }

  void _onAuth() {
    if (!mounted) return;
    setState(() {
      _sending = _auth.status == AuthStatus.sendingOtp;
      _banner = _auth.errorMessage;
    });
    // Only navigate while this page is on top — otherwise a verification
    // failure (which also lands on otpSent) would stack duplicate OTP pages.
    if (_auth.status == AuthStatus.otpSent &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).push(
        MaterialPageRoute(
            builder: (_) => OtpPage(
                controller: _auth, phone: _auth.fullPhone)),
      );
    }
  }

  @override
  void dispose() {
    _auth.removeListener(_onAuth);
    _phoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _phoneCtrl.text.trim();
    final err = _auth.usesEmailOtp
        ? (RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(text)
            ? null
            : 'Enter a valid email address')
        : validatePhone(text);
    setState(() => _error = err);
    if (err != null) return;
    await _auth.sendOtp(text);
  }

  @override
  Widget build(BuildContext context) {
    final emailMode = _auth.usesEmailOtp;
    return Scaffold(
      appBar: AppBar(
          leading: const BackButton(color: AppColors.ink)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Text('Welcome to ${AppBrand.name}',
                  style: AppTextStyles.pageTitle()),
              const SizedBox(height: 8),
              Text(
                  emailMode
                      ? 'Enter your email address to continue'
                      : 'Enter your phone number to continue',
                  style: AppTextStyles.secondary()),
              const SizedBox(height: 28),
              if (_banner != null) ...[
                ErrorBanner(message: _banner!),
                const SizedBox(height: 16),
              ],
              if (emailMode)
                TextField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  decoration: InputDecoration(
                    hintText: 'you@college.edu',
                    labelText: 'Email address',
                    errorText: _error,
                  ),
                  onChanged: (_) {
                    if (_error != null) {
                      setState(() => _error = null);
                    }
                  },
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 15),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.divider),
                      ),
                      child: Text('+91',
                          style: AppTextStyles.cardTitle()),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _phoneCtrl,
                        keyboardType: TextInputType.phone,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(10),
                        ],
                        decoration: InputDecoration(
                          hintText: '98765 43210',
                          errorText: _error,
                        ),
                        onChanged: (_) {
                          if (_error != null) {
                            setState(() => _error = null);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 12),
              Text(
                  emailMode
                      ? 'We\'ll send a verification code to your email.'
                      : 'We\'ll send a 4-digit verification code. Demo number: 12345 67890',
                  style: AppTextStyles.caption()),
              const SizedBox(height: 28),
              PrimaryButton(
                label: 'Continue',
                loading: _sending,
                loadingLabel: 'Sending...',
                onPressed: _submit,
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
