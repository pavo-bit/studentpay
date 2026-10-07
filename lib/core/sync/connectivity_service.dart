import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

/// Single connectivity boundary for sync/offline decisions.
///
/// Production uses [connectivity_plus]; tests inject [fake] so offline,
/// online and flapping networks are deterministic. On unexpected plugin
/// errors the check fails open (online) so server errors — not phantom
/// offline states — surface normally.
class ConnectivityService {
  final Future<bool> Function()? _isOnlineOverride;
  final Stream<bool>? _watchOverride;

  const ConnectivityService({
    Future<bool> Function()? isOnline,
    Stream<bool>? watch,
  })  : _isOnlineOverride = isOnline,
        _watchOverride = watch;

  /// Deterministic test double: fixed answer, controllable stream.
  factory ConnectivityService.fake({
    bool online = true,
    Stream<bool>? watch,
  }) {
    return ConnectivityService(
      isOnline: () async => online,
      watch: watch ?? Stream<bool>.value(online),
    );
  }

  Future<bool> isOnline() async {
    final check = _isOnlineOverride;
    if (check != null) return check();
    try {
      final res = await Connectivity().checkConnectivity();
      return !res.contains(ConnectivityResult.none);
    } catch (_) {
      return true;
    }
  }

  /// Emits true on restore, false on loss. Distinct values only.
  Stream<bool> watch() {
    final override = _watchOverride;
    if (override != null) return override.distinct();
    return Connectivity()
        .onConnectivityChanged
        .map((res) => !res.contains(ConnectivityResult.none))
        .distinct();
  }
}
