import 'package:flutter/material.dart';

/// Studentpe brand color system, derived from the logo:
/// Deep Navy → Blue → Violet → Purple, with a soft gradient treatment.
///
/// Financial semantic colors (success/warning/error) are intentionally kept
/// distinct from brand colors — alert semantics never change for branding.
abstract final class AppColors {
  // --- Brand core (from logo) ---
  static const deepNavy = Color(0xFF1E1B4B);
  static const brandBlue = Color(0xFF3B82F6);
  static const primary = Color(0xFF6C5BF5);
  static const primaryDark = Color(0xFF5546D6);
  static const brandViolet = Color(0xFF8B5CF6);
  static const brandPurple = Color(0xFF9D8FFF);
  static const primarySoft = Color(0xFFEDEBFF);

  /// Recommended selective-use gradient: Blue → Violet → Purple.
  /// Use for hero areas, logo backgrounds, primary actions, splash.
  static const brandGradientStart = Color(0xFF3B82F6);
  static const brandGradientMid = Color(0xFF6C5BF5);
  static const brandGradientEnd = Color(0xFF9D8FFF);
  static List<Color> get brandGradient =>
      const [brandGradientStart, brandGradientMid, brandGradientEnd];

  // --- Surfaces & text ---
  static const background = Color(0xFFF6F5FF);
  static const surface = Colors.white;
  static const surfaceVariant = Color(0xFFEFEDFF);

  static const ink = Color(0xFF191732);
  static const secondaryText = Color(0xFF6F6B8A);
  static const caption = Color(0xFF9A94B8);
  static const divider = Color(0xFFE9E6F7);

  // Design-token aliases used across branded surfaces.
  static const textPrimary = ink;
  static const textSecondary = secondaryText;
  static const border = divider;

  static const success = Color(0xFF1CA97A);
  static const successBg = Color(0xFFE4F7EF);

  static const warning = Color(0xFFB7791F);
  static const warningBg = Color(0xFFFFF3D9);
  static const warningBorder = Color(0xFFF0D49A);

  static const critical = Color(0xFFE5485D);
  static const criticalBg = Color(0xFFFDECEF);

  static const info = Color(0xFF3B82F6);

  static const balanceStart = Color(0xFF6C5BF5);
  static const balanceEnd = Color(0xFF9D8FFF);

  static const scanHeroStart = Color(0xFF1E1B4B);
  static const scanHeroEnd = Color(0xFF4C43C6);

  static List<Color> balanceGradient = const [balanceStart, balanceEnd];
}
