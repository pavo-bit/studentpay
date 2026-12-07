// Payment kinds, sources, categories, QR payloads and request records.
//
// Controlled vocabularies live here so Activity filtering, analytics and
// the Agent all agree. Widgets must use these — never ad-hoc strings.

/// Where a payment originated. Wire values are stable for ledger records.
enum PaymentSource {
  qr('qr'),
  phone('phone'),
  sendMoney('send_money'),
  requestMoney('request_money'),
  addMoney('add_money'),
  split('split'),
  settlement('settlement'),
  agent('agent'),
  merchant('merchant');

  final String value;
  const PaymentSource(this.value);

  static PaymentSource fromValue(String? v) =>
      PaymentSource.values.firstWhere(
        (s) => s.value == v,
        orElse: () => PaymentSource.merchant,
      );
}

/// Direction of money movement for the current user.
enum PaymentKind { debit, credit }

/// Controlled payment/spending categories. `spending` is the picker-safe
/// subset; `all` includes ledger-only types (top-ups, transfers,
/// settlements) that must never appear as spend categories.
abstract final class PaymentCategories {
  static const all = [
    'Food', 'Transport', 'Education', 'Shopping', 'Entertainment',
    'Bills', 'Mess', 'Health', 'Personal', 'Other',
    'Transfer', 'TopUp', 'Settlement', 'Received', 'Sent',
  ];
  static const spending = [
    'Food', 'Transport', 'Education', 'Shopping', 'Entertainment',
    'Bills', 'Mess', 'Health', 'Personal', 'Other',
  ];

  static bool isKnown(String c) => all.contains(c);
}

/// Demo environment marker. The UI renders [simulatedLabel] on every
/// success/receipt surface so demo money is never mistaken for real money.
enum PaymentEnvironment {
  demo('SIMULATED PAYMENT · DEMO ONLY — no real money moved.');

  final String simulatedLabel;
  const PaymentEnvironment(this.simulatedLabel);
}

/// Demo-safe QR payload: identifies the recipient ONLY. Never carries
/// amounts, balances or secrets. `studentpay://pay?v=1&uid=..&name=..&handle=..`
/// An optional `exp` (unix epoch seconds) lets issuers expire codes;
/// absent `exp` means no expiry. Expired codes are rejected outright.
class QrPayload {
  final String userId;
  final String displayName;
  final String handle;

  /// Expiry as unix epoch seconds, or null for no expiry.
  final int? expiresAt;
  const QrPayload({
    required this.userId,
    required this.displayName,
    required this.handle,
    this.expiresAt,
  });

  static const scheme = 'studentpay';
  static const currentVersion = 1;
  static const allowedKeys = {'v', 'uid', 'name', 'handle', 'exp', 'sig'};

  String encode() => Uri(
        scheme: scheme,
        host: 'pay',
        queryParameters: {
          'v': '$currentVersion',
          'uid': userId,
          'name': displayName,
          'handle': handle,
          if (expiresAt != null) 'exp': '$expiresAt',
        },
      ).toString();

  /// Null when the payload is not a valid Studentpe recipient code —
  /// including payloads with unknown/smuggled parameters, and expired codes.
  static QrPayload? tryParse(String raw, {DateTime? now}) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != scheme || uri.host != 'pay') {
      return null;
    }
    final q = uri.queryParameters;
    if (q['v'] != '$currentVersion') return null;
    // Allowlist: reject any unknown or smuggled query parameter.
    for (final key in q.keys) {
      if (!allowedKeys.contains(key)) return null;
    }
    final uid = (q['uid'] ?? '').trim();
    final name = (q['name'] ?? '').trim();
    final handle = (q['handle'] ?? '').trim();
    if (uid.isEmpty || name.isEmpty) return null;
    int? exp;
    if (q.containsKey('exp')) {
      exp = int.tryParse(q['exp']!);
      if (exp == null) return null;
      final at = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
      if (exp <= at) return null; // expired
    }
    return QrPayload(
        userId: uid, displayName: name, handle: handle, expiresAt: exp);
  }

  /// True when [raw] is a well-formed code that expired. Lets callers
  /// distinguish "expired" (paymentExpired) from malformed/foreign codes
  /// (recipientNotFound) without trusting any payload content.
  static bool isExpiredQr(String raw, {DateTime? now}) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != scheme || uri.host != 'pay') {
      return false;
    }
    final q = uri.queryParameters;
    if (q['v'] != '$currentVersion') return false;
    for (final key in q.keys) {
      if (!allowedKeys.contains(key)) return false;
    }
    if ((q['uid'] ?? '').trim().isEmpty ||
        (q['name'] ?? '').trim().isEmpty) {
      return false;
    }
    final exp = int.tryParse(q['exp'] ?? '');
    if (exp == null) return false;
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    return exp <= at;
  }
}

/// A money request: an obligation record, NOT a transaction.
/// Accepting it later routes through the same PaymentService.
enum PaymentRequestStatus { pending, accepted, declined }

class PaymentRequest {
  final String id;
  final String recipient;
  final double amount;
  final String reason;
  final PaymentRequestStatus status;
  final DateTime createdAt;
  const PaymentRequest({
    required this.id,
    required this.recipient,
    required this.amount,
    required this.reason,
    this.status = PaymentRequestStatus.pending,
    required this.createdAt,
  });

  PaymentRequest copyWith({PaymentRequestStatus? status}) => PaymentRequest(
        id: id,
        recipient: recipient,
        amount: amount,
        reason: reason,
        status: status ?? this.status,
        createdAt: createdAt,
      );
}
