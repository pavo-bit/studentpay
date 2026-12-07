import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:student_pay/app/app.dart';

void main() {
  testWidgets('Full demo login flow to dashboard responds to taps',
      (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final ch in [
      'plugins.it_nomads.com/flutter_secure_storage',
      'dev.fluttercommunity.plus/connectivity',
      'dev.fluttercommunity.plus/connectivity_status',
      'dexterous.com/flutter/local_notifications',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(ch), (call) async {
        if (call.method == 'check') return ['wifi'];
        if (call.method == 'initialize') return true;
        if (call.method == 'requestNotificationsPermission') return true;
        return null;
      });
    }

    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const StudentPayApp());
    await tester.pumpAndSettle();

    // 1. Welcome -> Phone
    await tester.tap(find.text('Get Started'));
    await tester.pumpAndSettle();

    // 2. Phone -> OTP
    await tester.enterText(find.byType(TextField), '1234567890');
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle(const Duration(seconds: 2));

    // 3. OTP -> Verifying -> Verified
    final otpFields = find.byType(TextField);
    await tester.enterText(otpFields.at(0), '1');
    await tester.enterText(otpFields.at(1), '2');
    await tester.enterText(otpFields.at(2), '3');
    await tester.enterText(otpFields.at(3), '4');
    await tester.pump();
    await tester.tap(find.text('Verify'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();

    // 4. Verified -> Profile
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    // 5. Profile -> Financial Setup
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Mayuresh');
    await tester.enterText(fields.at(1), 'MIT');
    await tester.enterText(fields.at(2), 'CS');
    await tester.pump();
    final saveProfileBtn = find.text('Continue');
    await tester.ensureVisible(saveProfileBtn);
    await tester.tap(saveProfileBtn);
    await tester.pumpAndSettle();

    // 6. Financial Setup -> Baseline
    final finBtn = find.text('Calculate my baseline');
    await tester.ensureVisible(finBtn);
    await tester.tap(finBtn);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 750));
    }
    await tester.pumpAndSettle();

    // 7. Baseline -> AppShell
    await tester.tap(find.text('Go to Studentpe'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    // 8. Tap on dashboard!
    expect(find.text('Available Balance'), findsOneWidget);
    await tester.tap(find.text('Add Money'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm'), findsOneWidget);
  });
}
