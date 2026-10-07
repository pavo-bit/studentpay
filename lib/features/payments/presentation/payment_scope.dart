import 'package:flutter/widgets.dart';
import '../domain/payment_service.dart';

/// Provides the shell-lifetime [PaymentService] to payment flows.
///
/// One service per shell = one shared idempotency horizon, one in-flight
/// guard set, one audit stream. Pages resolve it via [maybeOf] and fall
/// back to a locally built service (tests, standalone pumps) only when
/// no scope exists above them.
class PaymentScope extends InheritedWidget {
  final PaymentService service;
  const PaymentScope({
    super.key,
    required this.service,
    required super.child,
  });

  static PaymentService of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<PaymentScope>();
    assert(scope != null, 'PaymentScope not found above this widget');
    return scope!.service;
  }

  static PaymentService? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PaymentScope>()
      ?.service;

  /// Offline gate for payment flows. Demo builds are always online;
  /// Supabase reachability itself is enforced per-RPC with typed errors.
  /// Production shells may override this via [debugOnlineOverride] in
  /// tests (null = demo behavior).
  static bool? debugOnlineOverride;
  static Future<bool> ensureOnline() async => debugOnlineOverride ?? true;

  @override
  bool updateShouldNotify(PaymentScope oldWidget) =>
      service != oldWidget.service;
}
