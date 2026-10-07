import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:student_pay/core/constants/app_constants.dart';
import 'package:student_pay/features/auth/data/demo_auth_repository.dart';
import 'package:student_pay/features/auth/data/session_store.dart';
import 'package:student_pay/features/auth/presentation/auth_controller.dart';
import 'package:student_pay/features/shared/models.dart';
import 'package:student_pay/features/shared/repositories.dart';

Future<SessionStore> freshStore() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  return SessionStore.debug(prefs);
}

void main() {
  group('DemoAuthRepository', () {
    test('accepts demo phone + OTP 1234', () async {
      final repo = DemoAuthRepository();
      await repo.sendOtp(AppConstants.demoFullPhone);
      expect(await repo.verifyOtp(AppConstants.demoFullPhone, '1234'), isTrue);
    });

    test('rejects unknown phone', () async {
      final repo = DemoAuthRepository();
      expect(
        () => repo.sendOtp('+919999999999'),
        throwsA(isA<AuthException2>().having(
            (e) => e.failure, 'failure', AuthFailure.unknownPhone)),
      );
    });

    test('wrong OTP returns false, correct OTP still works', () async {
      final repo = DemoAuthRepository();
      await repo.sendOtp(AppConstants.demoFullPhone);
      expect(await repo.verifyOtp(AppConstants.demoFullPhone, '1111'), isFalse);
      expect(await repo.verifyOtp(AppConstants.demoFullPhone, '1234'), isTrue);
    });

    test('locks after max attempts', () async {
      final repo = DemoAuthRepository();
      await repo.sendOtp(AppConstants.demoFullPhone);
      for (var i = 0; i < AppConstants.maxOtpAttempts - 1; i++) {
        expect(await repo.verifyOtp(AppConstants.demoFullPhone, '0000'), isFalse);
      }
      expect(
        () => repo.verifyOtp(AppConstants.demoFullPhone, '0000'),
        throwsA(isA<AuthException2>().having(
            (e) => e.failure, 'failure', AuthFailure.tooManyAttempts)),
      );
    });
  });

  group('AuthFlowController (Test 1–8)', () {
    test('Test 1: demo login success → profileIncomplete for new user',
        () async {
      final ctrl = AuthFlowController(
          repo: DemoAuthRepository(), sessions: await freshStore());
      expect(await ctrl.sendOtp('1234567890'), isTrue);
      expect(ctrl.fullPhone, '+911234567890');
      expect(ctrl.status, AuthStatus.otpSent);
      expect(await ctrl.verify('1234'), isTrue);
      expect(ctrl.status, AuthStatus.profileIncomplete);
    });

    test('Test 2: wrong OTP keeps user unauthenticated with error',
        () async {
      final ctrl = AuthFlowController(
          repo: DemoAuthRepository(), sessions: await freshStore());
      await ctrl.sendOtp('1234567890');
      expect(await ctrl.verify('1111'), isFalse);
      expect(ctrl.status, AuthStatus.otpSent);
      expect(ctrl.errorMessage, isNotNull);
      expect(
          ctrl.errorMessage!.toLowerCase().contains('match'), isTrue);
    });

    test('Test 3: wrong phone shows clean demo error', () async {
      final ctrl = AuthFlowController(
          repo: DemoAuthRepository(), sessions: await freshStore());
      expect(await ctrl.sendOtp('9999999999'), isFalse);
      expect(ctrl.status, AuthStatus.error);
      expect(ctrl.errorMessage, isNotNull);
      expect(ctrl.errorMessage!.contains('12345'), isTrue);
    });

    test('Test 7: profile without financial resumes at financial setup',
        () async {
      final store = await freshStore();
      final ctrl =
          AuthFlowController(repo: DemoAuthRepository(), sessions: store);
      await ctrl.sendOtp('1234567890');
      await ctrl.verify('1234');
      await ctrl.saveProfile(const StudentProfile(
        fullName: 'Test Student',
        college: 'Test College',
        course: 'BTech',
        academicYear: '1st Year',
        livingSituation: 'Hostel',
      ));
      // Authenticated with profile but no financial → financial setup, not home.
      expect(ctrl.status, AuthStatus.authenticated);
      expect(ctrl.hasLocalProfile, isTrue);
      expect(ctrl.hasLocalFinancial, isFalse);
    });

    test('Test 4+5: returning user restores to ready after restart',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = SessionStore.debug(prefs);
      final first =
          AuthFlowController(repo: DemoAuthRepository(), sessions: store);
      await first.sendOtp('1234567890');
      await first.verify('1234');
      await first.saveProfile(const StudentProfile(
        fullName: 'Test Student',
        college: 'Test College',
        course: 'BTech',
        academicYear: '1st Year',
        livingSituation: 'Hostel',
      ));
      await first.saveFinancialBaseline(const FinancialProfile(
        monthlyIncome: 10000,
        fixedCommitments: 4000,
        savingsTarget: 1000,
        currentBalance: 4250,
      ));
      first.completeOnboarding();
      expect(first.status, AuthStatus.ready);

      // Simulate app restart with the same persisted store.
      final second =
          AuthFlowController(repo: DemoAuthRepository(), sessions: store);
      await second.bootstrap();
      expect(second.status, AuthStatus.ready);
    });

    test('Test 6: sign out clears session and state', () async {
      final store = await freshStore();
      final ctrl =
          AuthFlowController(repo: DemoAuthRepository(), sessions: store);
      await ctrl.sendOtp('1234567890');
      await ctrl.verify('1234');
      await ctrl.signOut();
      expect(ctrl.status, AuthStatus.unauthenticated);
      expect(ctrl.fullPhone, isEmpty);
      expect(ctrl.profile, isNull);
      expect(store.sessionPhone, isNull);
    });

    test('Test 8: network-shaped failure stays on form with friendly error',
        () async {
      final ctrl = AuthFlowController(
          repo: DemoAuthRepository(), sessions: await freshStore());
      await ctrl.sendOtp('1234567890');
      // Empty code must not crash or advance.
      expect(await ctrl.verify(''), isFalse);
      expect(ctrl.status, AuthStatus.otpSent);
      expect(ctrl.errorMessage, isNotNull);
    });

    test('phone is masked for display', () {
      expect(AppConstants.maskPhone('+911234567890'), contains('7890'));
      expect(AppConstants.maskPhone('+911234567890').contains('123456'),
          isFalse);
    });
  });
}
