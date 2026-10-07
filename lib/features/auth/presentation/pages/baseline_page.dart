import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/states.dart';
import '../auth_controller.dart';
import '../../../navigation/presentation/app_shell.dart';

class BaselinePage extends StatefulWidget {
  final AuthFlowController controller;
  const BaselinePage({super.key, required this.controller});

  @override
  State<BaselinePage> createState() => _BaselinePageState();
}

class _BaselinePageState extends State<BaselinePage> {
  final steps = const [
    'Calculating your spending baseline',
    'Analyzing commitments',
    'Preparing your safe-spending range',
    'Creating your financial profile',
  ];
  int _done = 0;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    for (var i = 0; i < steps.length; i++) {
      await Future.delayed(const Duration(milliseconds: 700));
      if (!mounted) return;
      setState(() => _done = i + 1);
    }
    if (!mounted) return;
    setState(() => _ready = true);
  }

  void _goHome() {
    widget.controller.completeOnboarding();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const AppShell()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_ready) ...[
                const LoadingState(
                  message: 'Understanding your finances...',
                ),
                const SizedBox(height: 28),
                ...List.generate(steps.length, (i) {
                  final active = i < _done;
                  final current = i == _done;
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        if (active)
                          const Icon(Icons.check_circle_rounded,
                              color: AppColors.success, size: 20)
                        else if (current)
                          const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: AppColors.primary),
                          )
                        else
                          const Icon(Icons.radio_button_unchecked_rounded,
                              color: AppColors.caption, size: 20),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            steps[i],
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                              color: active
                                  ? AppColors.ink
                                  : AppColors.secondaryText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 20),
                LinearProgressIndicator(
                  value: _done / steps.length,
                  backgroundColor: AppColors.primarySoft,
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(8),
                  minHeight: 8,
                ),
              ] else ...[
                const SuccessState(
                  title: 'Your financial baseline is ready',
                  message:
                      'We calculated your safe-spending range from your income and commitments.',
                ),
                const SizedBox(height: 32),
                PrimaryButton(
                    label: 'Go to ${AppBrand.name}', onPressed: _goHome),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
