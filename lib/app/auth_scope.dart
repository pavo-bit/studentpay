import 'package:flutter/material.dart';
import '../../features/auth/presentation/auth_controller.dart';

/// App-wide auth state holder. A single [AuthFlowController] is created at
/// startup and shared with every auth screen — no duplicate auth systems.
class AuthScope extends InheritedNotifier<AuthFlowController> {
  const AuthScope({
    super.key,
    required AuthFlowController controller,
    required super.child,
  }) : super(notifier: controller);

  static AuthFlowController of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<AuthScope>();
    assert(scope != null, 'AuthScope not found above this widget');
    return scope!.notifier!;
  }

  static AuthFlowController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AuthScope>()
        ?.notifier;
  }
}
