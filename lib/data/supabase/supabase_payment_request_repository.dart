import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/error/app_exception.dart';
import '../../features/shared/repositories.dart';

/// Production money-request repository backed by `payment_requests`.
///
/// A request is an obligation record, never a ledger transaction: creating
/// one moves no balances. Settlement routes through the same authoritative
/// payment path; only success marks the request `paid` (server-side via
/// the settle RPC / payment flow).
class SupabasePaymentRequestRepository implements PaymentRequestRepository {
  final SupabaseClient _client;
  SupabasePaymentRequestRepository(this._client);

  String get _uid => _client.auth.currentUser?.id ?? '';

  @override
  Future<List<MoneyRequest>> fetchAll() async {
    try {
      final rows = await _client
          .from('payment_requests')
          .select()
          .or('requester_id.eq.$_uid,recipient_id.eq.$_uid')
          .order('created_at', ascending: false)
          .limit(100);
      return (rows as List).map((r) {
        final m = Map<String, dynamic>.from(r as Map);
        return MoneyRequest(
          id: m['id'] as String,
          requesterId: m['requester_id'] as String,
          recipientId: m['recipient_id'] as String?,
          recipientLabel: m['recipient_label'] as String?,
          amount: ((m['amount'] as num?) ?? 0).toDouble(),
          note: m['note'] as String?,
          status: (m['status'] as String?) ?? 'pending',
        );
      }).toList();
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<MoneyRequest> createRequest({
    required String recipientId,
    required double amount,
    String? note,
    String? idempotencyKey,
  }) async {
    if (amount <= 0) {
      throw const AppException(
          AppErrorKind.validation, 'Enter a valid request amount.');
    }
    if (recipientId.trim().isEmpty) {
      throw const AppException(
          AppErrorKind.validation, 'Choose who to request money from.');
    }
    try {
      final res = await _client.rpc('request_money', params: {
        'p_recipient_id': recipientId,
        'p_amount': amount,
        'p_note': note,
        'p_idempotency_key': idempotencyKey,
      });
      final m = res is List && res.isNotEmpty
          ? Map<String, dynamic>.from(res.first as Map)
          : Map<String, dynamic>.from(res as Map);
      return MoneyRequest(
        id: m['id'] as String,
        requesterId: m['requester_id'] as String,
        recipientId: m['recipient_id'] as String?,
        recipientLabel: m['recipient_label'] as String?,
        amount: ((m['amount'] as num?) ?? amount).toDouble(),
        note: m['note'] as String?,
        status: (m['status'] as String?) ?? 'pending',
      );
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<void> cancelRequest(String requestId) async {
    try {
      await _client
          .from('payment_requests')
          .update({'status': 'cancelled'})
          .eq('id', requestId)
          .eq('requester_id', _uid);
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<MoneyRequest?> markRequestPaid(
    String requestId, {
    String? reference,
  }) async {
    // Reference intentionally unused: payment references live on the
    // settlement/transaction rows (see reconcile R5). Kept in the
    // signature for forward compatibility.
    try {
      final res = await _client.rpc('mark_request_paid', params: {
        'p_request_id': requestId,
      });
      final m = res is List && res.isNotEmpty
          ? Map<String, dynamic>.from(res.first as Map)
          : Map<String, dynamic>.from(res as Map);
      return MoneyRequest(
        id: m['id'] as String,
        requesterId: m['requester_id'] as String,
        recipientId: m['recipient_id'] as String?,
        recipientLabel: m['recipient_label'] as String?,
        amount: ((m['amount'] as num?) ?? 0).toDouble(),
        note: m['note'] as String?,
        status: (m['status'] as String?) ?? 'paid',
      );
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }
}
