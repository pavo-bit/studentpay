import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/error/app_exception.dart';

/// Client for the read-only `reconcile_ledger` RPC (migration 019).
///
/// Findings are observations, never repairs: the RPC writes nothing, and
/// this layer parses them into typed models for display/diagnostics.
/// Unknown check names parse (forward-compatible) rather than throwing.
class IntegrityFinding {
  final String check;
  final String entity;
  final String entityId;
  final String detail;
  const IntegrityFinding({
    required this.check,
    required this.entity,
    required this.entityId,
    required this.detail,
  });

  factory IntegrityFinding.fromJson(Map<String, dynamic> json) =>
      IntegrityFinding(
        check: (json['check'] as String?) ?? 'unknown',
        entity: (json['entity'] as String?) ?? 'unknown',
        entityId: (json['entity_id'] as String?) ?? '',
        detail: (json['detail'] as String?) ?? '',
      );

  @override
  String toString() => 'IntegrityFinding($check $entity:$entityId)';
}

/// Runs reconciliation for the signed-in user. Throws [AppException] on
/// transport/auth errors; returns possibly-empty findings otherwise.
Future<List<IntegrityFinding>> fetchIntegrityFindings(
  SupabaseClient client, {
  DateTime? since,
}) async {
  try {
    final res = await client.rpc('reconcile_ledger', params: {
      if (since != null) 'p_since': since.toIso8601String(),
    });
    final rows = res as List;
    return rows
        .map((r) => IntegrityFinding.fromJson(
            Map<String, dynamic>.from(r as Map)))
        .toList();
  } catch (e) {
    throw AppException.fromSupabase(e);
  }
}
