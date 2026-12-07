import 'package:flutter/foundation.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/error/app_exception.dart';
import '../../shared/models.dart';
import '../../shared/repositories.dart';
import '../data/demo_auth_repository.dart';
import '../data/session_store.dart';

/// Central authentication state — the source of truth for routing.
///
/// Lifecycle:
///   unauthenticated → sendingOtp → otpSent → verifyingOtp → authenticated
///     → (profile? financial? → ready) | profileIncomplete
///
/// The controller owns all auth business logic; screens only call
/// [sendOtp], [verify], [resend], [signOut], [saveProfile],
/// [saveFinancialBaseline] and render [status]/[errorMessage].
class AuthFlowController extends ChangeNotifier {
  final AuthRepository repo;
  SessionStore? sessions;

  AuthFlowController({AuthRepository? repo, this.sessions})
      : repo = repo ?? DemoAuthRepository();

  AuthStatus status = AuthStatus.unauthenticated;
  String fullPhone = '';
  String? errorMessage;
  StudentProfile? profile;
  FinancialProfile? financialProfile;

  bool bootstrapping = true;
  DateTime? _lastSendAt;
  bool _busy = false;
  bool _disposed = false;

  bool get usesEmailOtp => repo.usesEmailOtp;
  int get otpLength => usesEmailOtp ? 6 : AppConstants.otpLength;

  String get maskedPhone {
    if (fullPhone.contains('@')) {
      final parts = fullPhone.split('@');
      final local = parts.first;
      final prefix = local.isEmpty ? '' : local[0];
      return '$prefix***@${parts.last}';
    }
    return AppConstants.maskPhone(fullPhone);
  }

  /// Seconds remaining before a resend is allowed (0 = allowed now).
  int get resendInSeconds {
    if (_lastSendAt == null) return 0;
    final elapsed =
        DateTime.now().difference(_lastSendAt!).inSeconds;
    return (AppConstants.otpResendSeconds - elapsed).clamp(0, 1 << 30);
  }

  String? get _uid => repo.currentUserId ?? (fullPhone.isEmpty ? null : fullPhone);

  /// Stable identity for local records (auth uid in prod, phone in demo).
  String? get currentUid => _uid;

  /// Display name for greetings; empty when no profile cached.
  String get displayName => profile?.fullName ?? '';

  /// Edits the existing profile without disturbing auth state.
  Future<bool> updateProfile(StudentProfile p) async {
    try {
      final uid = _uid;
      if (uid != null && sessions != null) {
        await sessions!.saveProfile(uid, p);
      }
      profile = p;
      if (!_disposed) notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Edits financial data and triggers recalculation downstream.
  Future<bool> updateFinancial(FinancialProfile f) async {
    try {
      final uid = _uid;
      if (uid != null && sessions != null) {
        await sessions!.saveFinancial(uid, f);
      }
      financialProfile = f;
      if (!_disposed) notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  bool get hasLocalProfile {
    final uid = _uid;
    if (profile != null) return true;
    if (uid == null || sessions == null) return false;
    return sessions!.hasProfile(uid);
  }

  bool get hasLocalFinancial {
    final uid = _uid;
    if (financialProfile != null) return true;
    if (uid == null || sessions == null) return false;
    return sessions!.hasFinancial(uid);
  }

  void _set(AuthStatus s, {String? error}) {
    if (_disposed) return;
    status = s;
    errorMessage = error;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  // ---------------- bootstrap / restore ----------------

  /// Best-effort backend record init (profiles/financial/wallet via
  /// idempotent upserts). Never throws into the auth flow: demo repos
  /// no-op, offline failures are swallowed — onboarding never blocks on it.
  Future<void> _ensureRecords() async {
    try {
      final p = profile;
      await repo.ensureAppRecords(
        fullName: p?.fullName,
        college: p?.college,
        course: p?.course,
        academicYear: p?.academicYear,
        livingSituation: p?.livingSituation,
      );
    } catch (_) {
      // Backend init is advisory; auth state is decided by session data.
    }
  }

  /// Restores a persisted demo session on cold start and lands on the
  /// correct destination without forcing OTP again.
  Future<void> bootstrap() async {
    try {
      // Supabase mode: the client already restores its own session.
      if (repo.isSignedIn && repo.currentUserId != null) {
        fullPhone = '';
        await _ensureRecords();
        await _resolvePostAuth(remoteCheck: true);
        return;
      }
      final stored = sessions?.sessionPhone;
      if (stored != null && sessions!.isAuthed(stored)) {
        fullPhone = stored;
        final demo = repo is DemoAuthRepository ? repo as DemoAuthRepository : null;
        demo?.markSignedIn();
        await _resolvePostAuth(remoteCheck: false);
        return;
      }
      _set(AuthStatus.unauthenticated);
    } catch (_) {
      _set(AuthStatus.unauthenticated);
    } finally {
      bootstrapping = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// After identity is proven, decide new vs returning student.
  Future<void> _resolvePostAuth({required bool remoteCheck}) async {
    if (remoteCheck) {
      try {
        final remote = await repo.fetchOnboardingState();
        if (remote == OnboardingState.complete) {
          _set(AuthStatus.ready);
          return;
        }
        if (remote == OnboardingState.needsFinancial) {
          profile ??= sessions != null && _uid != null
              ? sessions!.readProfile(_uid!)
              : null;
          _set(AuthStatus.authenticated);
          return;
        }
        if (remote == OnboardingState.needsProfile) {
          _set(AuthStatus.profileIncomplete);
          return;
        }
      } catch (_) {
        // Fall through to local flags — never crash the flow.
      }
    }
    final uid = _uid;
    final hasP = uid != null &&
        (profile != null || (sessions?.hasProfile(uid) ?? false));
    final hasF = uid != null &&
        (financialProfile != null || (sessions?.hasFinancial(uid) ?? false));
    if (uid != null) {
      profile ??= sessions?.readProfile(uid);
    }
    if (!hasP) {
      _set(AuthStatus.profileIncomplete);
    } else if (!hasF) {
      _set(AuthStatus.authenticated);
    } else {
      _set(AuthStatus.ready);
    }
  }

  // ---------------- OTP ----------------

  /// Normalizes raw 10-digit input to +91… (or validates email when
  /// [usesEmailOtp] is enabled) and requests a verification code.
  /// Returns true when the OTP screen should open.
  Future<bool> sendOtp(String rawInput) async {
    if (_busy) return false;
    final trimmed = rawInput.trim();
    late final String normalized;
    if (usesEmailOtp || trimmed.contains('@')) {
      final emailOk = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(trimmed);
      if (!emailOk) {
        _set(AuthStatus.error, error: 'Enter a valid email address.');
        return false;
      }
      normalized = trimmed.toLowerCase();
    } else {
      final digits = rawInput.replaceAll(RegExp(r'\D'), '');
      if (digits.isEmpty || digits.length != 10) {
        _set(AuthStatus.error, error: 'Enter a valid 10-digit number.');
        return false;
      }
      normalized = '+91$digits';
    }
    _busy = true;
    _set(AuthStatus.sendingOtp);
    try {
      fullPhone = normalized;
      await repo.sendOtp(fullPhone);
      _lastSendAt = DateTime.now();
      _set(AuthStatus.otpSent);
      return true;
    } on AuthException2 catch (e) {
      _set(AuthStatus.error, error: _friendly(e.failure));
      return false;
    } on AppException catch (e) {
      _set(AuthStatus.error, error: e.message);
      return false;
    } catch (_) {
      _set(AuthStatus.error,
          error: 'We couldn\'t send the code. Check your connection and try again.');
      return false;
    } finally {
      _busy = false;
    }
  }

  Future<bool> resend() async {
    if (_busy || resendInSeconds > 0 || fullPhone.isEmpty) return false;
    _busy = true;
    try {
      await repo.sendOtp(fullPhone);
      _lastSendAt = DateTime.now();
      // Stay on the OTP screen: keep otpSent but clear errors.
      _set(AuthStatus.otpSent);
      return true;
    } on AuthException2 catch (e) {
      _set(AuthStatus.otpSent, error: _friendly(e.failure));
      return false;
    } catch (_) {
      _set(AuthStatus.otpSent,
          error: 'Couldn\'t resend the code. Please try again.');
      return false;
    } finally {
      _busy = false;
    }
  }

  Future<bool> verify(String code) async {
    if (_busy) return false;
    final trimmed = code.trim();
    if (trimmed.isEmpty) {
      _set(AuthStatus.otpSent, error: 'Enter the verification code.');
      return false;
    }
    if (trimmed.length != otpLength) {
      _set(AuthStatus.otpSent,
          error: 'Enter the $otpLength-digit code for $maskedPhone');
      return false;
    }
    _busy = true;
    _set(AuthStatus.verifyingOtp);
    try {
      final ok = await repo.verifyOtp(fullPhone, trimmed);
      if (!ok) {
        _set(AuthStatus.otpSent,
            error: 'That code didn\'t match. Check and try again.');
        return false;
      }
      final demo = repo is DemoAuthRepository ? repo as DemoAuthRepository : null;
      demo?.markSignedIn();
      final uid = _uid;
      if (uid != null && sessions != null) {
        await sessions!.saveSession(uid);
      }
      await _ensureRecords();
      await _resolvePostAuth(remoteCheck: true);
      return true;
    } on AuthException2 catch (e) {
      _set(AuthStatus.otpSent, error: _friendly(e.failure));
      return false;
    } on AppException catch (e) {
      _set(AuthStatus.otpSent, error: e.message);
      return false;
    } catch (_) {
      _set(AuthStatus.otpSent,
          error: 'Something went wrong during verification. Please try again.');
      return false;
    } finally {
      _busy = false;
    }
  }

  // ---------------- onboarding ----------------

  Future<void> saveProfile(StudentProfile p) async {
    _set(AuthStatus.creatingProfile);
    try {
      final uid = _uid;
      if (uid != null && sessions != null) {
        await sessions!.saveProfile(uid, p);
      }
      profile = p;
      await _ensureRecords();
      _set(AuthStatus.authenticated);
    } catch (_) {
      _set(AuthStatus.profileIncomplete,
          error: 'We couldn\'t save your profile. Please try again.');
    }
  }

  Future<void> saveFinancialBaseline(FinancialProfile f) async {
    _set(AuthStatus.settingFinancialBaseline);
    try {
      final uid = _uid;
      if (uid != null && sessions != null) {
        await sessions!.saveFinancial(uid, f);
      }
      financialProfile = f;
      await _ensureRecords();
      // Baseline page visualizes progress, then completes onboarding.
    } catch (_) {
      _set(AuthStatus.authenticated,
          error: 'We couldn\'t save your details. Please try again.');
    }
  }

  void completeOnboarding() => _set(AuthStatus.ready);

  // ---------------- sign out ----------------

  Future<void> signOut() async {
    try {
      final uid = _uid;
      if (uid != null) await sessions?.clearSession(uid);
      await repo.signOut();
      final demo = repo is DemoAuthRepository ? repo as DemoAuthRepository : null;
      demo?.markSignedOut();
    } catch (_) {
      // Sign-out must always land unauthenticated, even if backend fails.
    } finally {
      fullPhone = '';
      errorMessage = null;
      profile = null;
      financialProfile = null;
      _lastSendAt = null;
      _set(AuthStatus.unauthenticated);
    }
  }

  void reset() => _set(AuthStatus.unauthenticated);

  /// Driven by the app-level `authStateChanges` subscription (see app.dart):
  /// external sign-out, token expiry or account change lands here. Never
  /// calls `repo.signOut()` (that would loop back into the same stream);
  /// it only clears local state, mirroring [signOut]'s finally block.
  void handleExternalSignOut() {
    if (_disposed) return;
    fullPhone = '';
    errorMessage = null;
    profile = null;
    financialProfile = null;
    _lastSendAt = null;
    _set(AuthStatus.unauthenticated);
  }

  // ---------------- errors ----------------

  String _friendly(AuthFailure f) {
    switch (f) {
      case AuthFailure.unknownPhone:
        return 'Demo access isn\'t available for this number. Use 12345 67890 in demo mode.';
      case AuthFailure.invalidOtp:
        return 'That code didn\'t match. Check and try again.';
      case AuthFailure.emptyOtp:
        return 'Enter the verification code.';
      case AuthFailure.expiredOtp:
        return 'That code expired. Tap resend for a fresh one.';
      case AuthFailure.tooManyAttempts:
        return 'Too many attempts. Wait a bit, then tap resend to try again.';
      case AuthFailure.network:
        return 'You appear to be offline. Check your connection and try again.';
      case AuthFailure.server:
        return 'Something went wrong on our side. Please try again.';
    }
  }
}
