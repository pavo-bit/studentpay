import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_text_styles.dart';

class LoadingState extends StatelessWidget {
  final String message;
  final String? subMessage;
  const LoadingState({super.key, required this.message, this.subMessage});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(
          width: 48,
          height: 48,
          child: CircularProgressIndicator(
              strokeWidth: 4, color: AppColors.primary),
        ),
        const SizedBox(height: 20),
        Text(message,
            textAlign: TextAlign.center, style: AppTextStyles.pageTitle()),
        if (subMessage != null) ...[
          const SizedBox(height: 8),
          Text(subMessage!,
              textAlign: TextAlign.center, style: AppTextStyles.secondary()),
        ],
      ],
    );
  }
}

class SuccessState extends StatelessWidget {
  final String title;
  final String message;
  const SuccessState(
      {super.key, required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.6, end: 1.0),
          duration: const Duration(milliseconds: 500),
          curve: Curves.elasticOut,
          builder: (context, scale, child) =>
              Transform.scale(scale: scale, child: child),
          child: Container(
            width: 88,
            height: 88,
            decoration: const BoxDecoration(
              color: AppColors.successBg,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.check_rounded,
                color: AppColors.success, size: 48),
          ),
        ),
        const SizedBox(height: 20),
        Text(title,
            textAlign: TextAlign.center, style: AppTextStyles.pageTitle()),
        const SizedBox(height: 8),
        Text(message,
            textAlign: TextAlign.center, style: AppTextStyles.secondary()),
      ],
    );
  }
}

class ErrorBanner extends StatelessWidget {
  final String message;
  const ErrorBanner({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.criticalBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.critical.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline,
              color: AppColors.critical, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message,
                style:
                    AppTextStyles.body(color: AppColors.critical)),
          ),
        ],
      ),
    );
  }
}

