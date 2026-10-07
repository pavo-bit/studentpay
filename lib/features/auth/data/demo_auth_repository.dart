import '../../../core/constants/app_constants.dart';
import '../../shared/repositories.dart';

/// DEVELOPMENT / DEMO ONLY authentication.
///
/// Accepts exactly one credential pair:
///   phone +911234567890 / OTP 1234
/// No SMS is sent. Any other phone is rejected; wrong OTPs count toward
/// [AppConstants.maxOtpAttempts] before locking with too-many-attempts.
///
/// Production path ([SupabaseAuthRepository]) replaces this class without
/// touching any screen, controller, or routing code.
class DemoAuthRepository extends AuthRepository {
  DemoAuthRepository();

  int _attempts = 0;
  int get attempts => _attempts;
  bool _signedIn = false;

  void _resetAttempts() => _attempts = 0;

  @override
  Future<void> sendOtp(String fullPhone) async {
    await Future.delayed(const Duration(milliseconds: 900));
    if (fullPhone != AppConstants.demoFullPhone) {
      throw const AuthException2(AuthFailure.unknownPhone);
    }
    _resetAttempts();
  }

  @override
  Future<bool> verifyOtp(String fullPhone, String code) async {
    await Future.delayed(const Duration(milliseconds: 1100));
    if (fullPhone != AppConstants.demoFullPhone) {
      throw const AuthException2(AuthFailure.unknownPhone);
    }
    if (code.isEmpty) {
      throw const AuthException2(AuthFailure.emptyOtp);
    }
    if (_attempts >= AppConstants.maxOtpAttempts) {
      throw const AuthException2(AuthFailure.tooManyAttempts);
    }
    if (code == AppConstants.demoOtp) {
      _resetAttempts();
      return true;
    }
    _attempts++;
    if (_attempts >= AppConstants.maxOtpAttempts) {
      throw const AuthException2(AuthFailure.tooManyAttempts);
    }
    return false;
  }

  @override
  Future<void> signOut() async {
    _resetAttempts();
    _signedIn = false;
  }

  @override
  bool get isSignedIn => _signedIn;

  @override
  String? get currentUserId => _signedIn ? AppConstants.demoFullPhone : null;

  /// Called by the controller after a successful demo verification so the
  /// in-memory session flag tracks reality.
  void markSignedIn() => _signedIn = true;

  void markSignedOut() => _signedIn = false;
}
