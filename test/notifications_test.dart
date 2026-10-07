import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:student_pay/core/finance/finance_engine.dart';
import 'package:student_pay/core/notifications/app_notification.dart';
import 'package:student_pay/core/notifications/notification_hub.dart';
import 'package:student_pay/core/notifications/notification_policy.dart';
import 'package:student_pay/core/notifications/notification_provider.dart';
import 'package:student_pay/core/notifications/notification_store.dart';
import 'package:student_pay/core/notifications/proactive_alerts.dart';
import 'package:student_pay/features/profile/data/profile_models.dart';
import 'package:student_pay/features/shared/models.dart';

const _prefs = NotificationPrefs();
final _mondayNoon = DateTime(2026, 10, 5, 12); // a Monday

AppAlert _alert(String key, AppAlertKind kind) => AppAlert(
      key: key,
      kind: kind,
      severity: AppAlertSeverity.warning,
      title: key,
      body: key,
      deepLink: 'studentpe://home',
    );

Future<SharedPreferences> _prefsStore() async {
  SharedPreferences.setMockInitialValues({});
  return SharedPreferences.getInstance();
}

void main() {
  group('NotificationPolicy (pure)', () {
    test('quiet hours wrap past midnight', () {
      expect(
          NotificationPolicy.inQuietHours(
              DateTime(2026, 10, 5, 23, 30), _prefs),
          isTrue);
      expect(
          NotificationPolicy.inQuietHours(
              DateTime(2026, 10, 6, 7, 59), _prefs),
          isTrue);
      expect(
          NotificationPolicy.inQuietHours(
              DateTime(2026, 10, 6, 8, 0), _prefs),
          isFalse);
      expect(
          NotificationPolicy.inQuietHours(
              DateTime(2026, 10, 6, 12), _prefs),
          isFalse);
    });

    test('daytime window does not wrap', () {
      const day = NotificationPrefs(
          quietStartMinutes: 13 * 60, quietEndMinutes: 14 * 60);
      expect(
          NotificationPolicy.inQuietHours(
              DateTime(2026, 10, 6, 13, 30), day),
          isTrue);
      expect(
          NotificationPolicy.inQuietHours(
              DateTime(2026, 10, 6, 12), day),
          isFalse);
    });

    test('gate order: mute, disabled, snooze, quiet, cap, dupe', () {
      AppAlert a(AppAlertKind k) => _alert('k', k);
      String? gate({
        bool muted = false,
        NotificationPrefs prefs = _prefs,
        DateTime? snoozedUntil,
        DateTime? at,
        int today = 0,
        DateTime? last,
      }) =>
          NotificationPolicy.blockedReason(
            alert: a(AppAlertKind.heavySpending),
            prefs: prefs,
            now: at ?? _mondayNoon,
            deliveredToday: today,
            lastDeliveredAt: last,
            snoozedUntil: snoozedUntil,
            muted: muted,
          );
      expect(gate(muted: true), 'muted');
      expect(
          gate(
              prefs: _prefs.copyWith(heavySpending: false)),
          'disabled_in_settings');
      expect(
          gate(
              snoozedUntil:
                  _mondayNoon.add(const Duration(hours: 1))),
          'snoozed');
      expect(
          gate(at: DateTime(2026, 10, 6, 2)), 'quiet_hours');
      expect(gate(today: 3), 'daily_cap');
      expect(
          gate(last: _mondayNoon.subtract(const Duration(hours: 1))),
          'duplicate');
      expect(gate(), isNull);
    });
  });

  group('NotificationStore', () {
    test('history capped, day counts, snooze/mute, clearUser', () async {
      final store = NotificationStore(await _prefsStore());
      for (var i = 0; i < 105; i++) {
        await store.record(
            'u1',
            DeliveredNotification(
              key: 'k$i',
              title: 't',
              body: 'b',
              deepLink: 'studentpe://home',
              deliveredAt: _mondayNoon,
            ));
      }
      expect((await store.history('u1')).length, 100);
      expect(await store.deliveredToday('u1', now: _mondayNoon),
          105);
      await store.snooze('u1', 'k1', const Duration(hours: 2),
          now: _mondayNoon);
      expect(await store.snoozedUntil('u1', 'k1'),
          _mondayNoon.add(const Duration(hours: 2)));
      await store.setMuted('u1', 'k1', true);
      expect(await store.isMuted('u1', 'k1'), isTrue);
      expect(await store.lastDeliveredAt('u1', 'k104'),
          _mondayNoon);
      await store.clearUser('u1');
      expect(await store.history('u1'), isEmpty);
      expect(await store.deliveredToday('u1', now: _mondayNoon), 0);
    });
  });

  group('ProactiveAlertEngine (deterministic)', () {
    List<AppAlert> run({
      double balance = 4250,
      double safeToday = 233,
      double spentToday = 85,
      double monthSpent = 1000,
      double income = 12000,
      double fixed = 4000,
      List<Goal> goals = const [],
      List<DebtEntry> debts = const [],
      DateTime? runway,
      DateTime? now,
    }) =>
        ProactiveAlertEngine.evaluate(
          balance: balance,
          safeToday: safeToday,
          spentToday: spentToday,
          normalDaily: 340,
          runway: runway ?? DateTime(2026, 10, 19),
          monthSpent: monthSpent,
          monthlyIncome: income,
          fixedCommitments: fixed,
          savingsTarget: 1000,
          allowanceDay: 1,
          savedThisMonth: 0,
          goals: goals,
          debts: debts,
          now: now ?? _mondayNoon,
        );

    test('heavy spending fires on pace, silent otherwise', () {
      expect(
          run(spentToday: 850)
              .where((a) => a.kind == AppAlertKind.heavySpending),
          hasLength(1));
      expect(
          run(spentToday: 100)
              .where((a) => a.kind == AppAlertKind.heavySpending),
          isEmpty);
    });

    test('runway tiers: critical <=3d, warning <=7d', () {
      final crit = run(runway: DateTime(2026, 10, 7));
      expect(
          crit
              .where((a) =>
                  a.kind == AppAlertKind.runwayRisk &&
                  a.severity == AppAlertSeverity.critical),
          hasLength(1));
      final warn = run(runway: DateTime(2026, 10, 11));
      expect(
          warn
              .where((a) =>
                  a.kind == AppAlertKind.runwayRisk &&
                  a.severity == AppAlertSeverity.warning),
          hasLength(1));
      expect(
          run(runway: DateTime(2026, 11, 30),
                  now: DateTime(2026, 10, 5, 12))
              .where((a) => a.kind == AppAlertKind.runwayRisk),
          isEmpty);
    });

    test('goal at risk needs parseable date; unparseable skipped', () {
      const dated = Goal(
          id: 'g1',
          name: 'Laptop',
          current: 1000,
          target: 30000,
          targetDateLabel: 'Oct 20, 2026');
      final atRisk = run(goals: const [dated], safeToday: 10);
      expect(
          atRisk.where((a) => a.kind == AppAlertKind.goalAtRisk),
          hasLength(1));
      const dateless = Goal(
          id: 'g2', name: 'Trip', current: 0, target: 50000);
      expect(
          run(goals: const [dateless])
              .where((a) => a.kind == AppAlertKind.goalAtRisk),
          isEmpty);
    });

    test('debts, recurring, weekly, month-end rules', () {
      const owe = DebtEntry(
          id: 'd1', person: 'Aman', amount: 500, owedToYou: false);
      expect(
          run(debts: const [owe])
              .where((a) => a.kind == AppAlertKind.debtAging),
          hasLength(1));
      expect(
          run().where((a) => a.kind == AppAlertKind.debtAging),
          isEmpty);
      // Recurring due within 3 days of the 1st.
      expect(
          run(now: DateTime(2026, 10, 30, 12))
              .where((a) => a.kind == AppAlertKind.recurringDue),
          hasLength(1));
      // Weekly review fires on Sundays (Oct 4 2026 is a Sunday).
      expect(
          run(now: DateTime(2026, 10, 4, 12))
              .where((a) => a.kind == AppAlertKind.weeklyReview),
          hasLength(1));
      expect(
          run().where((a) => a.kind == AppAlertKind.weeklyReview),
          isEmpty);
      // Month-end risk: balance below commitments.
      expect(
          run(balance: 1000, fixed: 4000)
              .where((a) => a.kind == AppAlertKind.monthEndRisk),
          hasLength(1));
    });
  });

  group('NotificationHub', () {
    Future<NotificationHub> hub(NoopNotificationProvider provider,
        SharedPreferences prefs) async {
      final h = NotificationHub(
        provider: provider,
        store: NotificationStore(prefs),
        loadPrefs: (_) async => _prefs,
      );
      await h.initialize();
      return h;
    }

    Future<List<HubResult>> evaluate(NotificationHub h) =>
        h.evaluateAndNotify(
          uid: 'u1',
          balance: 4250,
          safeToday: 233,
          spentToday: 850,
          normalDaily: 340,
          runway: DateTime(2026, 10, 19),
          monthSpent: 1000,
          monthlyIncome: 12000,
          fixedCommitments: 4000,
          savingsTarget: 1000,
          allowanceDay: 1,
          savedThisMonth: 0,
          goals: const [],
          debts: const [],
          now: _mondayNoon,
        );

    test('delivers newly-fired alerts and records history', () async {
      final provider = NoopNotificationProvider();
      final h = await hub(provider, await _prefsStore());
      final results = await evaluate(h);
      final delivered = results
          .where((r) => r.decision == HubDecision.delivered)
          .toList();
      expect(delivered, isNotEmpty);
      expect(provider.delivered.length, delivered.length);
      expect(
          provider.delivered
              .every((d) => (d['payload'] as String).startsWith('studentpe://')),
          isTrue);
      h.dispose();
    });

    test('second run dedupes; quiet hours skip honestly', () async {
      final provider = NoopNotificationProvider();
      final store = NotificationStore(await _prefsStore());
      final h = NotificationHub(
        provider: provider,
        store: store,
        loadPrefs: (_) async => _prefs,
      );
      await h.initialize();
      await evaluate(h);
      final firstCount = provider.delivered.length;
      expect(firstCount, greaterThan(0));
      final again = await evaluate(h);
      expect(
          again.every((r) =>
              r.decision == HubDecision.skipped &&
              r.reason == 'duplicate'),
          isTrue);
      expect(provider.delivered.length, firstCount);
      h.dispose();
    });

    test('denied permission records skip, never delivery', () async {
      final provider = NoopNotificationProvider()
        ..permissionGranted = false;
      final h = await hub(provider, await _prefsStore());
      final results = await evaluate(h);
      expect(results, isNotEmpty);
      expect(
          results.every((r) =>
              r.decision == HubDecision.skipped &&
              r.reason == 'permission_denied'),
          isTrue);
      expect(provider.delivered, isEmpty);
      h.dispose();
    });

    test('every producible alert link is allow-listed', () async {
      final provider = NoopNotificationProvider();
      await hub(provider, await _prefsStore());
      final scenarios = [
        _mondayNoon,
        DateTime(2026, 10, 4, 12), // Sunday
        DateTime(2026, 10, 30, 12), // pre-allowance
        DateTime(2026, 10, 6, 2), // quiet hours (skipped, still listed)
      ];
      for (final at in scenarios) {
        final alerts = ProactiveAlertEngine.evaluate(
          balance: 500,
          safeToday: 5,
          spentToday: 2000,
          normalDaily: 340,
          runway: DateTime(2026, 10, 7),
          monthSpent: 11000,
          monthlyIncome: 12000,
          fixedCommitments: 4000,
          savingsTarget: 1000,
          allowanceDay: 1,
          savedThisMonth: 0,
          goals: const [
            Goal(
                id: 'g1',
                name: 'Laptop',
                current: 0,
                target: 30000,
                targetDateLabel: 'Oct 20, 2026'),
          ],
          debts: const [
            DebtEntry(
                id: 'd1',
                person: 'Aman',
                amount: 900,
                owedToYou: false),
          ],
          now: at,
        );
        expect(alerts, isNotEmpty);
        for (final a in alerts) {
          expect(NotificationHub.allowedRoutes, contains(a.deepLink),
              reason: 'alert ${a.key}');
        }
      }
    });
  });

  group('Engine snapshot feeds the hub without fabrication', () {
    test('heavy engine state yields a heavy alert end to end', () async {
      final engine = FinanceEngine.fromMocks(); // spent 850 vs 340
      final provider = NoopNotificationProvider();
      final h = NotificationHub(
        provider: provider,
        store: NotificationStore(await _prefsStore()),
        loadPrefs: (_) async => _prefs,
      );
      await h.initialize();
      final results = await h.evaluateAndNotify(
        uid: 'u1',
        balance: engine.balance,
        safeToday: engine.safeToday,
        spentToday: engine.spentToday,
        normalDaily: engine.normalDaily,
        runway: engine.runway,
        monthSpent: engine.monthSpent,
        monthlyIncome: 12000,
        fixedCommitments: 4000,
        savingsTarget: 1000,
        allowanceDay: 1,
        savedThisMonth: engine.savedThisMonth,
        goals: const [],
        debts: const [],
        now: _mondayNoon,
      );
      expect(
          results
              .where((r) =>
                  r.alert.kind == AppAlertKind.heavySpending &&
                  r.decision == HubDecision.delivered),
          hasLength(1));
      h.dispose();
    });
  });
}
