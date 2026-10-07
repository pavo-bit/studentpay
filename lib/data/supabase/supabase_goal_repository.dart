import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/error/app_exception.dart';
import '../../features/shared/models.dart';
import '../../features/shared/repositories.dart';
import 'mappers.dart';

/// Production GoalRepository backed by `savings_goals` + `goal_contributions`.
/// Balance integrity: `current_amount` is only advanced by the
/// `add_goal_contribution` RPC, never by direct client UPDATE.
class SupabaseGoalRepository implements GoalRepository {
  final SupabaseClient _client;
  SupabaseGoalRepository(this._client);

  String get _uid => _client.auth.currentUser?.id ?? '';

  @override
  List<Goal> all() => const [];

  @override
  Future<List<Goal>> fetchAll() async {
    try {
      final rows = await _client
          .from('savings_goals')
          .select()
          .eq('user_id', _uid)
          .order('created_at', ascending: false);
      return (rows as List)
          .map((r) => SupabaseMappers.goalFromRow(
              Map<String, dynamic>.from(r as Map)))
          .toList();
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<Goal> createGoal({
    required String name,
    required double target,
    DateTime? targetDate,
    String? category,
  }) async {
    if (name.trim().isEmpty || target <= 0) {
      throw const AppException(AppErrorKind.validation,
          'Give your goal a name and a valid target amount.');
    }
    try {
      final row = await _client
          .from('savings_goals')
          .insert({
            'user_id': _uid,
            'name': name.trim(),
            'target_amount': target,
            'target_date': targetDate?.toIso8601String().split('T').first,
            'category': category,
          })
          .select()
          .single();
      return SupabaseMappers.goalFromRow(
          Map<String, dynamic>.from(row as Map));
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<Goal> addSavings({
    required String goalId,
    required double amount,
    String? note,
    String? idempotencyKey,
  }) async {
    if (amount <= 0) {
      throw const AppException(
          AppErrorKind.validation, 'Enter a valid savings amount.');
    }
    try {
      // Trusted RPC validates ownership + amount and advances current_amount
      // atomically, then returns the authoritative goal row.
      final res = await _client.rpc('add_goal_contribution', params: {
        'p_goal_id': goalId,
        'p_amount': amount,
        'p_note': note,
        'p_idempotency_key': idempotencyKey,
      });
      final row = res is List && res.isNotEmpty
          ? Map<String, dynamic>.from(res.first as Map)
          : Map<String, dynamic>.from(res as Map);
      return SupabaseMappers.goalFromRow(row);
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<Goal> editTarget({
    required String goalId,
    required double target,
  }) async {
    if (target <= 0) {
      throw const AppException(
          AppErrorKind.validation, 'Enter a valid target amount.');
    }
    try {
      final row = await _client
          .from('savings_goals')
          .update({'target_amount': target})
          .eq('id', goalId)
          .eq('user_id', _uid)
          .select()
          .single();
      return SupabaseMappers.goalFromRow(
          Map<String, dynamic>.from(row as Map));
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<void> deleteGoal({required String goalId}) async {
    try {
      await _client
          .from('savings_goals')
          .delete()
          .eq('id', goalId)
          .eq('user_id', _uid);
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }
}
