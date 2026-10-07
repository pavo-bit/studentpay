/// Central Studentpe brand configuration.
///
/// Single source of truth for the user-facing product identity.
/// Do NOT hardcode "Studentpe" in widgets — import [AppBrand] instead.
///
/// Internal technical identifiers (package name `student_pay`, Supabase
/// tables/RPCs, bundle IDs) are intentionally NOT renamed: branding and
/// internal architecture are separate concerns.
abstract final class AppBrand {
  static const String name = 'Studentpe';
  static const String tagline = 'Pay. Understand. Predict. Improve.';
  static const String agentName = 'Studentpe Agent';
  static const String supportEmail = 'help@studentpe.app';
  static const String versionLabel = 'Studentpe · v1.0.0';
  static const String simulatedLabel = 'SIMULATED PAYMENT';
}

abstract final class AppConstants {
  static const appName = AppBrand.name;
  static const defaultCountryCode = '+91';
  static const otpLength = 4;
  static const otpResendSeconds = 30;
  static const maxOtpAttempts = 5;

  // ------------------------------------------------------------------
  // DEVELOPMENT / DEMO credentials ONLY. Never real SMS auth.
  // The demo phone/OTP live here and in DemoAuthRepository — nowhere else.
  // Production uses SupabaseAuthRepository + a real SMS provider.
  // ------------------------------------------------------------------
  static const demoPhoneDigits = '1234567890';
  static const demoOtp = '1234';

  /// Normalized demo identity used as the demo user id.
  static const demoFullPhone = '+911234567890';

  static String maskPhone(String fullPhone) {
    final digits = fullPhone.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 4) return fullPhone;
    final last4 = digits.substring(digits.length - 4);
    final cc = fullPhone.startsWith('+') ? '+${digits.substring(0, digits.length - 10)} ' : '';
    return '$cc••••••$last4';
  }
}
