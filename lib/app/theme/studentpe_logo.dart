import 'package:flutter/material.dart';

import '../../core/constants/app_constants.dart';
import 'app_colors.dart';
import 'app_text_styles.dart';

/// Studentpe brand mark — code-drawn logo tile.
///
/// Concept: stylized `S` (Student) on a Blue → Violet → Purple gradient,
/// with graduation-cap symbolism (mortarboard notch), a payment/movement
/// arrow, and a ₹ accent. Rounded modern geometry, friendly and
/// recognizable at very small sizes.
///
/// The full wordmark itself lives in the shipped logo asset
/// (`assets/branding/`); this widget is the in-app source of truth so
/// branding never depends on a single binary, and it carries the
/// `Studentpe logo` accessibility label.
class StudentpeMark extends StatelessWidget {
  final double size;
  final double borderRadiusFactor;
  const StudentpeMark({super.key, this.size = 46, this.borderRadiusFactor = 0.32});

  @override
  Widget build(BuildContext context) {
    final r = size * borderRadiusFactor;
    return Semantics(
      label: 'Studentpe logo',
      image: true,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppColors.brandGradientStart,
              AppColors.brandGradientMid,
              AppColors.brandGradientEnd,
            ],
          ),
          borderRadius: BorderRadius.circular(r),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withValues(alpha: 0.30),
              blurRadius: size * 0.25,
              offset: Offset(0, size * 0.08),
            ),
          ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Stylized S.
            Text(
              'S',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: size * 0.58,
                height: 1.0,
                letterSpacing: -size * 0.02,
              ),
            ),
            // Graduation-cap notch (mortarboard) — top edge accent.
            Positioned(
              top: size * 0.10,
              child: Container(
                width: size * 0.44,
                height: size * 0.07,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.90),
                  borderRadius: BorderRadius.circular(size * 0.035),
                ),
              ),
            ),
            // Payment / movement arrow.
            Positioned(
              right: size * 0.08,
              bottom: size * 0.10,
              child: Icon(
                Icons.north_east_rounded,
                color: Colors.white.withValues(alpha: 0.95),
                size: size * 0.26,
              ),
            ),
            // ₹ accent chip.
            Positioned(
              left: size * 0.08,
              bottom: size * 0.10,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: size * 0.07,
                  vertical: size * 0.015,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(size * 0.10),
                ),
                child: Text(
                  '₹',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: size * 0.20,
                    height: 1.1,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full lockup: [Studentpe Icon] Studentpe (+ optional tagline).
///
/// Use for Welcome, auth screens, About, onboarding heroes.
class StudentpeLogo extends StatelessWidget {
  final double markSize;
  final bool showTagline;
  final TextStyle? nameStyle;
  const StudentpeLogo({
    super.key,
    this.markSize = 46,
    this.showTagline = false,
    this.nameStyle,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Studentpe logo',
      image: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StudentpeMark(size: markSize),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppBrand.name,
                  style: nameStyle ?? AppTextStyles.sectionTitle(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (showTagline)
                  Text(AppBrand.tagline, style: AppTextStyles.caption()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Stacked equivalent for narrow mobile layouts.
class StudentpeLogoCompact extends StatelessWidget {
  final double markSize;
  final bool showTagline;
  const StudentpeLogoCompact({super.key, this.markSize = 64, this.showTagline = false});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Studentpe logo',
      image: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          StudentpeMark(size: markSize),
          const SizedBox(height: 10),
          Text(AppBrand.name, style: AppTextStyles.sectionTitle()),
          if (showTagline) ...[
            const SizedBox(height: 2),
            Text(AppBrand.tagline, style: AppTextStyles.caption()),
          ],
        ],
      ),
    );
  }
}

/// Wordmark only, for space-constrained surfaces.
class StudentpeWordmark extends StatelessWidget {
  final TextStyle? style;
  const StudentpeWordmark({super.key, this.style});

  @override
  Widget build(BuildContext context) {
    return Text(AppBrand.name, style: style ?? AppTextStyles.sectionTitle());
  }
}
