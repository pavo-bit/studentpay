import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/error/app_exception.dart';
import '../../features/shared/repositories.dart';

/// Supabase Auth (phone OTP). Keeps the existing AuthRepository contract so
/// the onboarding UI is untouched.
class SupabaseAuthRepository extends AuthRepository {
  final SupabaseClient _client;
  SupabaseAuthRepository(this._client);

  @override
  Future<void> sendOtp(String fullPhone) async {
    try {
      await _client.auth.signInWithOtp(phone: fullPhone);
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<bool> verifyOtp(String fullPhone, String code) async {
    try {
      final res = await _client.auth.verifyOTP(
        type: OtpType.sms,
        phone: fullPhone,
        token: code,
      );
      return res.session != null;
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<void> signOut() => _client.auth.signOut();

  @override
  Stream<bool> authStateChanges() =>
      _client.auth.onAuthStateChange.map((s) => s.session != null);

  @override
  bool get isSignedIn => _client.auth.currentSession != null;

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  /// New vs returning student detection: auth.users.id → profiles.user_id.
  /// Never identifies users by phone number once authenticated.
  @override
  Future<OnboardingState?> fetchOnboardingState() async {
    final user = _client.auth.currentUser;
    if (user == null) return null;
    try {
      final profile = await _client
          .from('profiles')
          .select('id')
          .eq('user_id', user.id)
          .maybeSingle();
      if (profile == null) return OnboardingState.needsProfile;
      final financial = await _client
          .from('financial_profiles')
          .select('id')
          .eq('user_id', user.id)
          .maybeSingle();
      if (financial == null) return OnboardingState.needsFinancial;
      return OnboardingState.complete;
    } catch (_) {
      return null;
    }
  }

  /// Ensures profile + financial_profile + wallet rows exist exactly once.
  /// Called after onboarding; uses idempotent upserts gated by RLS.
  /// [fullName] null/empty (first-login bootstrap) skips the profile
  /// upsert — a blank row would corrupt new-vs-returning detection —
  /// while wallet + financial rows are still ensured.
  @override
  Future<void> ensureAppRecords({
    String? fullName,
    String? college,
    String? course,
    String? academicYear,
    String? livingSituation,
  }) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw const AppException(
          AppErrorKind.unauthorized, 'Please sign in first.');
    }
    try {
      final name = fullName?.trim() ?? '';
      if (name.isNotEmpty) {
        await _client.from('profiles').upsert({
          'user_id': user.id,
          'full_name': name,
          'college_name': college,
          'course': course,
          'academic_year': academicYear,
          'living_situation': livingSituation,
        }, onConflict: 'user_id');
      }
      await _client.from('financial_profiles').upsert(
          {'user_id': user.id},
          onConflict: 'user_id');
      await _client.from('wallets').upsert(
          {'user_id': user.id, 'currency': 'INR', 'status': 'active'},
          onConflict: 'user_id');
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }
}
