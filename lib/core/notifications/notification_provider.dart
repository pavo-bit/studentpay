import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Device notification delivery boundary.
///
/// Implementations:
/// - [LocalNotificationProvider]: real on-device delivery via
///   flutter_local_notifications (Android channel + Darwin settings).
///   Push (FCM) can replace this class later without touching callers:
///   the hub only depends on this interface.
/// - [NoopNotificationProvider]: tests / unsupported platforms. Records
///   calls in memory so tests assert delivery attempts honestly, and
///   never pretends anything reached a device.
abstract class NotificationProvider {
  /// Prepares channels/settings. [onSelect] receives deep-link payloads
  /// when the user taps a notification.
  Future<bool> initialize({required void Function(String? payload) onSelect});

  /// Requests the OS permission. Returns true when notifications may be
  /// shown. Never throws — false means "not permitted".
  Future<bool> requestPermission();

  /// Best-effort current permission state.
  Future<bool> get areEnabled;

  Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  });

  Future<void> cancel(int id);
  Future<void> cancelAll();
}

class LocalNotificationProvider implements NotificationProvider {
  static const String channelId = 'studentpe_alerts';
  static const String channelName = 'Financial alerts';

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _ready = false;

  @override
  Future<bool> initialize(
      {required void Function(String? payload) onSelect}) async {
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: true,
          requestSoundPermission: true,
          requestBadgePermission: true,
        ),
      );
      final ok = await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: (response) =>
            onSelect(response.payload),
      );
      _ready = ok ?? false;
      return _ready;
    } catch (_) {
      _ready = false;
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        final granted =
            await android?.requestNotificationsPermission();
        return granted ?? false;
      }
      if (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS) {
        final ios = _plugin.resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin>();
        final granted = await ios?.requestPermissions(
          alert: true,
          badge: true,
          sound: true,
        );
        return granted ?? false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> get areEnabled async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        return await android?.areNotificationsEnabled() ?? false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  NotificationDetails _details() => const NotificationDetails(
        android: AndroidNotificationDetails(
          channelId,
          channelName,
          channelDescription: 'Spending, runway and goal alerts.',
        ),
        iOS: DarwinNotificationDetails(),
      );

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    if (!_ready) return;
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: _details(),
      payload: payload,
    );
  }

  @override
  Future<void> cancel(int id) async {
    if (!_ready) return;
    await _plugin.cancel(id: id);
  }

  @override
  Future<void> cancelAll() async {
    if (!_ready) return;
    await _plugin.cancelAll();
  }
}

/// Test/unsupported-platform provider. Records every call; [delivered]
/// means "the hub attempted delivery through this provider" — callers
/// must not present it as on-device delivery.
class NoopNotificationProvider implements NotificationProvider {
  final List<Map<String, Object?>> delivered = [];
  bool permissionGranted = true;

  @override
  Future<bool> initialize(
      {required void Function(String? payload) onSelect}) async {
    return true;
  }

  @override
  Future<bool> requestPermission() async => permissionGranted;

  @override
  Future<bool> get areEnabled async => permissionGranted;

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    String? payload,
  }) async {
    delivered.add({
      'id': id,
      'title': title,
      'body': body,
      'payload': payload,
    });
  }

  @override
  Future<void> cancel(int id) async {
    delivered.removeWhere((e) => e['id'] == id);
  }

  @override
  Future<void> cancelAll() async {
    delivered.clear();
  }
}
