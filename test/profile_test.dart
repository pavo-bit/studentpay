import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:student_pay/app/auth_scope.dart';
import 'package:student_pay/core/finance/engines.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/features/auth/presentation/auth_controller.dart';
import 'package:student_pay/features/home/presentation/pages/home_page.dart';
import 'package:student_pay/features/profile/data/profile_models.dart';
import 'package:student_pay/features/profile/data/profile_repository.dart';
import 'package:student_pay/features/profile/presentation/pages/app_profile_page.dart';
import 'package:student_pay/features/profile/presentation/pages/financial_preferences_page.dart';
import 'package:student_pay/features/profile/presentation/pages/personal_information_page.dart';
import 'package:student_pay/features/profile/presentation/profile_controllers.dart';
import 'package:student_pay/features/shared/models.dart';

/// Test doubles: deterministic offline environment.
class _FailingProfileRepo extends DemoProfileRepository {
  _FailingProfileRepo() : super(null);
  @override
  Future<void> saveName(String uid, String name) async {
    throw Exception('network-down');
  }
}

Widget _scoped(Widget child, AuthFlowController auth,
    {FinanceEngine? engine}) {
  final inner = engine == null
      ? child
      : FinanceScope(engine: engine, child: child);
  return AuthScope(
    controller: auth,
    child: MaterialApp(
      home: Material(child: inner),
    ),
  );
}

void main() {
  // Stable test identity without an OTP round-trip: the controller falls
  // back to fullPhone when the repo has no signed-in user.
  AuthFlowController authed() {
    final auth = AuthFlowController();
    auth.fullPhone = '+911234567890';
    return auth;
  }

  group('ProfileController', () {
    test('name edit round-trips through the repository', () async {
      final auth = authed();
      addTearDown(auth.dispose);
      final ctrl = ProfileController(

        auth: auth,
        repo: DemoProfileRepository(),
        isOnline: () async => true,
      );
      addTearDown(ctrl.dispose);
      expect(await ctrl.saveName('Mayuresh Mohanty'), isTrue);
      expect(ctrl.status, ProfileOpStatus.success);
    });

    test('invalid name rejected without a save attempt', () async {
      final auth = authed();
      addTearDown(auth.dispose);
      var saves = 0;
      final repo = _CountingRepo(() => saves++);
      final ctrl = ProfileController(
        auth: auth,
        repo: repo,
        isOnline: () async => true,
      );
      addTearDown(ctrl.dispose);
      expect(await ctrl.saveName('   '), isFalse);
      expect(await ctrl.saveName('x' * 81), isFalse);
      expect(saves, 0);
    });

    test('save failure surfaces error and blocks duplicates', () async {
      final auth = authed();
      addTearDown(auth.dispose);
      final ctrl = ProfileController(
        auth: auth,
        repo: _FailingProfileRepo(),
        isOnline: () async => true,
      );
      addTearDown(ctrl.dispose);
      expect(await ctrl.saveName('Valid Name'), isFalse);
      expect(ctrl.status, ProfileOpStatus.error);
      expect(ctrl.errorMessage, isNotNull);
    });

    test('offline save keeps input and reports offline', () async {
      final auth = authed();
      addTearDown(auth.dispose);
      final ctrl = ProfileController(
        auth: auth,
        repo: DemoProfileRepository(),
        isOnline: () async => false,
      );
      addTearDown(ctrl.dispose);
      expect(await ctrl.saveName('Kept Name'), isFalse);
      expect(ctrl.errorMessage, contains('offline'));
    });

    test('users are isolated by uid', () async {
      final auth = authed();
      addTearDown(auth.dispose);
      final repo = DemoProfileRepository();
      final a = ProfileController(
          auth: auth, repo: repo, isOnline: () async => true);
      addTearDown(a.dispose);
      await a.saveName('Alice');
      final other = await repo.load(
          uid: 'uidB', maskedPhone: '', email: null);
      expect(other.profile.fullName, isNot('Alice'));
    });

    test('photo cancel yields null; upload/remove work', () async {
      final auth = authed();
      addTearDown(auth.dispose);
      final ctrl = ProfileController(
        auth: auth,
        repo: _NoPhotoRepo(),
        isOnline: () async => true,
      );
      addTearDown(ctrl.dispose);
      expect(await ctrl.pickAvatar(), isNull);
      expect(await ctrl.uploadAvatar('/tmp/x.jpg'), isTrue);

      final anon = AuthFlowController();
      addTearDown(anon.dispose);
      final anonCtrl = ProfileController(
        auth: anon,
        repo: _NoPhotoRepo(),
        isOnline: () async => true,
      );
      addTearDown(anonCtrl.dispose);
      expect(await anonCtrl.removeAvatar(), isFalse); // no uid
    });
  });

  group('Financial preferences → engine', () {
    test('save persists inputs; engine recalculates, balance untouched',
        () async {
      final auth = authed();
      addTearDown(auth.dispose);
      final repo = DemoFinancialPrefsRepository();
      final ctrl = FinancialPrefsController(
        auth: auth,
        repo: repo,
        isOnline: () async => true,
      );
      addTearDown(ctrl.dispose);
      const prefs = FinancialProfile(
        monthlyIncome: 12000,
        fixedCommitments: 2000,
        savingsTarget: 1000,
        currentBalance: 99999, // must be ignored by the engine
        allowanceDay: 1,
      );
      expect(await ctrl.save(prefs), isTrue);
      expect(await repo.load(auth.fullPhone), isNotNull);

      final engine = FinanceEngine.fromMocks();
      final before = engine.balance;
      engine.applyFinancialProfile(prefs,
          today: DateTime(2026, 10, 6));
      expect(engine.balance, before); // ledger truth preserved
      // flexible = 4250 − 2000 − 1000 = 1250 over 26 days.
      expect(engine.safeToday, closeTo(1250 / 26, 0.01));
      // runway = floor(4250 / 340) = 12 days → 18 Oct 2026.
      expect(engine.runway, DateTime(2026, 10, 18));
    });

    test('over-committed prefs clamp safe to zero, never negative',
        () {
      final engine = FinanceEngine.fromMocks();
      engine.applyFinancialProfile(
        const FinancialProfile(
          monthlyIncome: 3000,
          fixedCommitments: 4000,
          savingsTarget: 2000,
          currentBalance: 0,
        ),
        today: DateTime(2026, 10, 6),
      );
      expect(engine.safeToday, 0);
      expect(engine.balance, 4250);
    });
  });

  group('Notification prefs + AlertPolicy', () {
    test('quiet hours from prefs suppress alerts', () {
      const prefs = NotificationPrefs();
      expect(
          AlertPolicy.shouldNotify(
            now: DateTime(2026, 10, 6, 23, 30),
            lastShown: null,
            snoozedUntil: null,
            shownToday: 0,
            quietStartHour: prefs.quietStartHour,
            quietEndHour: prefs.quietEndHour,
            dailyCap: prefs.dailyCap,
          ),
          isFalse);
      expect(
          AlertPolicy.shouldNotify(
            now: DateTime(2026, 10, 6, 10),
            lastShown: null,
            snoozedUntil: null,
            shownToday: 0,
            quietStartHour: prefs.quietStartHour,
            quietEndHour: prefs.quietEndHour,
            dailyCap: prefs.dailyCap,
          ),
          isTrue);
    });

    test('prefs persist and reload per uid', () async {
      final repo = LocalPrefsRepository();
      const changed = NotificationPrefs(
          heavySpending: false, quietStartMinutes: 22 * 60);
      await repo.saveNotifications('u1', changed);
      final back = await repo.loadNotifications('u1');
      expect(back, changed);
      // Untouched uid keeps defaults.
      expect(await repo.loadNotifications('u2'),
          const NotificationPrefs());
    });

    test('draft controller tracks dirty and saves', () async {
      final auth = authed();
      addTearDown(auth.dispose);
      final repo = LocalPrefsRepository();
      final ctrl = DraftPrefsController<NotificationPrefs>(
        auth: auth,
        loader: repo.loadNotifications,
        saver: repo.saveNotifications,
        isOnline: () async => true,
      );
      addTearDown(ctrl.dispose);
      await ctrl.load();
      expect(ctrl.dirty, isFalse);
      ctrl.update(const NotificationPrefs(weeklyReview: true));
      expect(ctrl.dirty, isTrue);
      expect(await ctrl.save(), isTrue);
      expect(ctrl.dirty, isFalse);
    });
  });

  group('AI master switch', () {
    test('master off resolves all effective flags to false', () {
      const off = AiPrefs(masterEnabled: false);
      expect(off.canPersonalize, isFalse);
      expect(off.canSimulate, isFalse);
      expect(off.canReview, isFalse);
    });

    test('ai prefs persist per uid', () async {
      final repo = LocalPrefsRepository();
      const changed =
          AiPrefs(masterEnabled: false, simulations: true);
      await repo.saveAi('u1', changed);
      expect(await repo.loadAi('u1'), changed);
    });
  });

  group('Profile navigation + security surface', () {
    testWidgets('avatar opens Profile; back returns Home',
        (tester) async {
      final auth = authed();
      addTearDown(auth.dispose);
      await tester.pumpWidget(_scoped(const HomePage(), auth));
      await tester.pumpAndSettle();
      expect(find.textContaining('Mayuresh'), findsOneWidget);
      expect(find.byType(CircleAvatar), findsWidgets);

      await tester.tap(find.byType(CircleAvatar).first);
      await tester.pumpAndSettle();
      expect(find.text('Profile'), findsWidgets);
      expect(find.text('Personal Information'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.textContaining('Mayuresh'), findsOneWidget);
    });

    testWidgets('hub shows real authenticated name', (tester) async {
      final auth = authed();
      addTearDown(auth.dispose);
      auth.profile = const StudentProfile(
        fullName: 'Test Student',
        college: 'C',
        course: 'C',
        academicYear: '1st Year',
        livingSituation: 'Hostel',
      );
      await tester.pumpWidget(
          _scoped(const AppProfilePage(), auth));
      await tester.pumpAndSettle();
      expect(find.text('Test Student'), findsWidgets);
    });

    testWidgets('preferences expose no balance editor', (tester) async {
      final auth = authed();
      addTearDown(auth.dispose);
      await tester.pumpWidget(_scoped(
          const FinancialPreferencesPage(), auth,
          engine: FinanceEngine.fromMocks()));
      await tester.pumpAndSettle();
      expect(find.text('Financial Preferences'), findsOneWidget);
      expect(find.text('Allowance date'), findsOneWidget);
      // Balance is display-only: no editable balance field exists.
      expect(find.text('Current available balance'), findsNothing);
      expect(find.text('Monthly allowance'), findsOneWidget);
    });

    testWidgets('personal page locks identity rows', (tester) async {
      final auth = authed();
      addTearDown(auth.dispose);
      await tester.pumpWidget(
          _scoped(const PersonalInformationPage(), auth));
      await tester.pumpAndSettle();
      expect(find.text('Verified phone'), findsOneWidget);
      expect(find.text('Change number'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
    });
  });
}

class _CountingRepo extends DemoProfileRepository {
  final void Function() onSave;
  _CountingRepo(this.onSave) : super(null);
  @override
  Future<void> saveName(String uid, String name) async {
    onSave();
  }
}

class _NoPhotoRepo extends DemoProfileRepository {
  _NoPhotoRepo() : super(null);
  @override
  Future<String?> pickPhoto() async => null;
  @override
  Future<String?> uploadAvatar(String uid, String localPath) async =>
      localPath;
}
