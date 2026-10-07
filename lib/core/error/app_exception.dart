import 'package:supabase_flutter/supabase_flutter.dart';

/// Application-level error taxonomy. Widgets map these to friendly copy;
/// raw PostgREST/Postgres messages never reach the UI.
enum AppErrorKind {
  network,
  unauthorized,
  forbidden,
  validation,
  duplicate,
  notFound,
  transactionFailed,
  server,
}

class AppException implements Exception {
  final AppErrorKind kind;
  final String message;
  const AppException(this.kind, this.message);

  @override
  String toString() => message;

  static AppException fromSupabase(Object e) {
    final msg = e.toString();
    if (e is AuthException) {
      return AppException(AppErrorKind.unauthorized, _authMessage(e));
    }
    if (e is PostgrestException) {
      // 23505 = unique violation → idempotent duplicate.
      if (e.code == '23505' || msg.contains('duplicate key')) {
        return const AppException(AppErrorKind.duplicate,
            'This has already been processed. Please check before retrying.');
      }
      if (e.code == '42501' || e.code == '403' || msg.contains('policy')) {
        return const AppException(AppErrorKind.forbidden,
            'You do not have access to this record.');
      }
      if (e.code == 'PGRST116' || e.code == 'P0002') {
        return const AppException(
            AppErrorKind.notFound, 'Record not found.');
      }
      // Financial validation errors raised by RPCs (amount/reference/state).
      if (e.code == '22003' ||
          e.code == '22004' ||
          msg.contains('Invalid amount') ||
          msg.contains('Reference required') ||
          msg.contains('Splits required')) {
        return const AppException(AppErrorKind.validation,
            'Some details look invalid. Please review and try again.');
      }
      // State conflicts: debt/goal/request no longer in a workable state.
      if (e.code == '22000' ||
          msg.contains('not open') ||
          msg.contains('no longer pending') ||
          msg.contains('Goal is closed')) {
        return const AppException(AppErrorKind.transactionFailed,
            'This item changed state. Please refresh and try again.');
      }
      // Locked / wallet-state errors.
      if (e.code == '55000' ||
          e.code == '55006' ||
          msg.contains('not active')) {
        return const AppException(AppErrorKind.transactionFailed,
            'Your wallet is not available for this operation right now.');
      }
      if (e.code != null && e.code!.startsWith('23')) {
        return const AppException(AppErrorKind.validation,
            'Some details look invalid. Please review and try again.');
      }
      if (e.code != null && e.code!.startsWith('40')) {
        return const AppException(AppErrorKind.unauthorized,
            'Your session expired. Please sign in again.');
      }
      return AppException(AppErrorKind.server,
          'Something went wrong on our side. Please try again.');
    }
    if (msg.contains('SocketException') ||
        msg.contains('Network') ||
        msg.contains('Failed host lookup') ||
        msg.contains('ClientException')) {
      return const AppException(AppErrorKind.network,
          'You appear to be offline. Please check your connection.');
    }
    return const AppException(AppErrorKind.server,
        'Something went wrong. Please try again.');
  }

  static String _authMessage(AuthException e) {
    final m = e.message.toLowerCase();
    if (m.contains('expired') || m.contains('invalid')) {
      return 'Your session expired. Please sign in again.';
    }
    if (m.contains('otp') || m.contains('code')) {
      return 'We couldn\'t verify your number. Please check the code and try again.';
    }
    return 'Authentication failed. Please try again.';
  }

  /// Friendly copy for financial writes that never confirmed server-side.
  static const unconfirmedPayment = AppException(
    AppErrorKind.transactionFailed,
    'Payment status could not be confirmed. '
    'Please check your activity before trying again.',
  );
}
