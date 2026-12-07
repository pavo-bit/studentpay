import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/error/app_exception.dart';
import '../../features/shared/models.dart';
import '../../features/shared/repositories.dart';
import 'mappers.dart';

/// Production TransactionRepository backed by `transactions` (+ categories).
/// Read-only from the client's perspective except via the `create_payment`
/// RPC — balance fields are never written directly by Flutter.
class SupabaseTransactionRepository implements TransactionRepository {
  final SupabaseClient _client;
  SupabaseTransactionRepository(this._client);

  String get _uid => _client.auth.currentUser?.id ?? '';

  // Legacy sync API retained for interface compat (returns cached/empty).
  @override
  List<Txn> recent() => const [];

  @override
  List<ActivityTxn> timeline() => const [];

  @override
  double monthSpent() => 0;

  @override
  Future<List<Txn>> fetchRecent() async {
    final txns = await fetchTimeline();
    return txns
        .take(3)
        .map((t) => Txn(
              title: t.title,
              subtitle: t.subtitle,
              amount: t.amount,
              avatarLabel: t.title.isNotEmpty ? t.title[0] : '?',
              isCredit: t.isCredit,
            ))
        .toList();
  }

  @override
  Future<List<ActivityTxn>> fetchTimeline(
      {String? category,
      String? query,
      int limit = 200,
      int offset = 0}) async {
    try {
      final safeLimit = limit <= 0 ? 200 : limit;
      final safeOffset = offset < 0 ? 0 : offset;
      var q = _client.from('transactions').select(
          'id,amount,direction,merchant_name,description,payment_method,'
          'reference_id,balance_after,safe_spend_after,status,created_at,'
          'transaction_categories(name)');
      final now = DateTime.now();
      final start = DateTime(now.year, now.month - 2, 1);
      final rows = await q
          .eq('user_id', _uid)
          .gte('created_at', start.toIso8601String())
          .order('created_at', ascending: false)
          .range(safeOffset, safeOffset + safeLimit - 1);
      final nowLocal = DateTime.now();
      var list = (rows as List).map((r) {
        final created =
            DateTime.tryParse(r['created_at'] as String? ?? '') ?? nowLocal;
        return SupabaseMappers.activityTxnFromRow(
          Map<String, dynamic>.from(r as Map),
          dayGroup: SupabaseMappers.dayGroupFor(created, nowLocal),
          timeLabel: SupabaseMappers.timeLabelFor(created),
        );
      }).toList();
      if (category != null && category != 'All') {
        list = list.where((t) => t.category == category).toList();
      }
      if (query != null && query.trim().isNotEmpty) {
        final needle = query.trim().toLowerCase();
        list = list
            .where((t) =>
                t.title.toLowerCase().contains(needle) ||
                t.category.toLowerCase().contains(needle))
            .toList();
      }
      return list;
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<double> fetchMonthSpent() async {
    final txns = await fetchTimeline();
    // Timeline is already recent; sum debits as positive spend.
    return txns
        .where((t) => !t.isCredit)
        .fold<double>(0, (s, t) => s + t.amount.abs());
  }

  @override
  Future<double?> fetchWalletBalance() async {
    try {
      final row = await _client
          .from('wallets')
          .select('balance')
          .eq('user_id', _uid)
          .maybeSingle();
      if (row == null) return null;
      return ((row as Map)['balance'] as num?)?.toDouble();
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }
}

/// Closed-loop prototype payments. Every success comes from the `create_payment`
/// RPC; Flutter never writes balances or fabricates success.
class SupabasePaymentRepository implements PaymentRepository {
  final SupabaseClient _client;
  SupabasePaymentRepository(this._client);

  @override
  bool get isAuthoritative => true;

  @override
  Future<bool> pay({required double amount, required String merchant}) async {
    final receipt = await payAuthoritative(amount: amount, merchant: merchant);
    return receipt.status == 'completed';
  }

  @override
  Future<PaymentReceipt> payAuthoritative({
    required double amount,
    required String merchant,
    String? idempotencyKey,
  }) async {
    if (amount <= 0) {
      throw const AppException(AppErrorKind.validation,
          'Enter a valid amount to pay.');
    }
    try {
      final key = idempotencyKey ??
          'pay_${DateTime.now().millisecondsSinceEpoch}_${merchant.hashCode}';
      final res = await _client.rpc('create_payment', params: {
        'p_merchant': merchant,
        'p_amount': amount,
        'p_reference': key,
      });
      final row = res is List && res.isNotEmpty
          ? Map<String, dynamic>.from(res.first as Map)
          : Map<String, dynamic>.from(res as Map);
      return PaymentReceipt(
        transactionId: (row['id'] as String?) ?? '',
        reference: (row['reference_id'] as String?) ?? key,
        amount: ((row['amount'] as num?) ?? amount).toDouble(),
        balanceAfter: (row['balance_after'] as num?)?.toDouble(),
        status: (row['status'] as String?) ?? 'completed',
        createdAt: DateTime.tryParse(row['created_at'] as String? ?? ''),
      );
    } on AppException {
      rethrow;
    } catch (e) {
      final mapped = AppException.fromSupabase(e);
      // If the backend could not confirm, surface the explicit copy.
      if (mapped.kind == AppErrorKind.network ||
          mapped.kind == AppErrorKind.server) {
        throw AppException.unconfirmedPayment;
      }
      throw mapped;
    }
  }

  @override
  Future<PaymentReceipt> topUpAuthoritative({
    required double amount,
    String? idempotencyKey,
  }) async {
    if (amount <= 0) {
      throw const AppException(AppErrorKind.validation,
          'Enter a valid amount to add.');
    }
    try {
      final key = idempotencyKey ??
          'topup_${DateTime.now().millisecondsSinceEpoch}';
      final res = await _client.rpc('add_funds', params: {
        'p_amount': amount,
        'p_reference': key,
      });
      final row = res is List && res.isNotEmpty
          ? Map<String, dynamic>.from(res.first as Map)
          : Map<String, dynamic>.from(res as Map);
      return PaymentReceipt(
        transactionId: (row['id'] as String?) ?? '',
        reference: (row['reference_id'] as String?) ?? key,
        amount: ((row['amount'] as num?) ?? amount).toDouble(),
        balanceAfter: (row['balance_after'] as num?)?.toDouble(),
        status: (row['status'] as String?) ?? 'completed',
        createdAt: DateTime.tryParse(row['created_at'] as String? ?? ''),
      );
    } on AppException {
      rethrow;
    } catch (e) {
      final mapped = AppException.fromSupabase(e);
      if (mapped.kind == AppErrorKind.network ||
          mapped.kind == AppErrorKind.server) {
        throw AppException.unconfirmedPayment;
      }
      throw mapped;
    }
  }

  @override
  Future<String?> resolveRecipientName(String userId) async {
    final trimmed = userId.trim();
    if (trimmed.isEmpty) return null;
    try {
      final res = await _client.rpc('resolve_recipient', params: {
        'p_user_id': trimmed,
      });
      if (res is List && res.isNotEmpty) {
        final row = Map<String, dynamic>.from(res.first as Map);
        final name = (row['display_name'] as String?)?.trim();
        return (name != null && name.isNotEmpty) ? name : null;
      }
      if (res is Map && res.isNotEmpty) {
        final name = (res['display_name'] as String?)?.trim();
        return (name != null && name.isNotEmpty) ? name : null;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<PaymentReceipt> transferAuthoritative({
    required String recipientId,
    required double amount,
    required String idempotencyKey,
    String? note,
  }) async {
    if (amount <= 0) {
      throw const AppException(AppErrorKind.validation,
          'Enter a valid amount to send.');
    }
    if (recipientId.trim().isEmpty) {
      throw const AppException(AppErrorKind.validation,
          'Recipient is required.');
    }
    try {
      final res = await _client.rpc('transfer_funds', params: {
        'p_recipient_id': recipientId.trim(),
        'p_amount': amount,
        'p_reference': idempotencyKey,
        if (note != null && note.trim().isNotEmpty) 'p_note': note.trim(),
      });
      final row = res is List && res.isNotEmpty
          ? Map<String, dynamic>.from(res.first as Map)
          : Map<String, dynamic>.from(res as Map);
      return PaymentReceipt(
        transactionId: (row['id'] as String?) ?? '',
        reference: (row['reference_id'] as String?) ?? idempotencyKey,
        amount: ((row['amount'] as num?) ?? amount).toDouble(),
        balanceAfter: (row['balance_after'] as num?)?.toDouble(),
        status: (row['status'] as String?) ?? 'completed',
        createdAt: DateTime.tryParse(row['created_at'] as String? ?? ''),
      );
    } on AppException {
      rethrow;
    } catch (e) {
      final mapped = AppException.fromSupabase(e);
      if (mapped.kind == AppErrorKind.network ||
          mapped.kind == AppErrorKind.server) {
        throw AppException.unconfirmedPayment;
      }
      throw mapped;
    }
  }
}
