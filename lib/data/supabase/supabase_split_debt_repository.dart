import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/error/app_exception.dart';
import '../../features/shared/models.dart';
import '../../features/shared/repositories.dart';

/// Production split/debt repositories backed by expense_groups* + debts*.
/// Reads are RLS-gated to groups the user belongs to; writes go through RPCs
/// (`create_group_expense`, `settle_debt`) that validate membership/amounts.
class SupabaseSplitRepository implements SplitRepository {
  final SupabaseClient _client;
  SupabaseSplitRepository(this._client);

  String get _uid => _client.auth.currentUser?.id ?? '';

  @override
  List<SplitExpense> all() => const [];

  @override
  Future<List<SplitExpense>> fetchAll() async {
    try {
      // Groups where current user is a member.
      final memberships = await _client
          .from('group_members')
          .select('group_id')
          .eq('user_id', _uid);
      final groupIds = (memberships as List)
          .map((m) => (m as Map)['group_id'] as String)
          .toList();
      if (groupIds.isEmpty) return const [];
      final expenses = await _client
          .from('group_expenses')
          .select(
              'id,group_id,total_amount,description,expense_groups(name),expense_splits(user_id,share_amount,status)')
          .inFilter('group_id', groupIds)
          .order('created_at', ascending: false)
          .limit(50);
      return (expenses as List).map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        final splits = ((m['expense_splits'] as List?) ?? [])
            .map((s) => Map<String, dynamic>.from(s as Map))
            .toList();
        final myShare = splits
            .where((s) => s['user_id'] == _uid)
            .fold<double>(
                0, (s, x) => s + ((x['share_amount'] as num?) ?? 0).toDouble());
        return SplitExpense(
          id: m['id'] as String,
          title: (m['description'] as String?) ??
              ((m['expense_groups'] is Map)
                  ? ((m['expense_groups'] as Map)['name'] as String? ??
                      'Shared expense')
                  : 'Shared expense'),
          total: ((m['total_amount'] as num?) ?? 0).toDouble(),
          paidByYou: 0,
          yourShare: myShare,
          groupId: m['group_id'] as String?,
          participants: splits
              .map((s) => SplitParticipant(
                    name: s['user_id'] == _uid
                        ? 'You'
                        : 'Member ${(s['user_id'] as String).substring(0, 4)}',
                    share: ((s['share_amount'] as num?) ?? 0).toDouble(),
                    settled: (s['status'] as String?) == 'paid',
                  ))
              .toList(),
        );
      }).toList();
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<List<ExpenseGroup>> fetchGroups() async {
    try {
      // RLS scopes rows to owned/member groups; no client-side filtering.
      final rows = await _client
          .from('expense_groups')
          .select('id,name,description,owner_id')
          .order('created_at', ascending: false)
          .limit(50);
      return (rows as List).map((r) {
        final m = Map<String, dynamic>.from(r as Map);
        return ExpenseGroup(
          id: m['id'] as String,
          name: (m['name'] as String?) ?? 'Group',
          description: m['description'] as String?,
          ownerId: m['owner_id'] as String?,
        );
      }).toList();
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<ExpenseGroup> createGroup({
    required String name,
    String? description,
  }) async {
    final clean = name.trim();
    if (clean.isEmpty || clean.length > 80) {
      throw const AppException(AppErrorKind.validation,
          'Give your group a name (up to 80 characters).');
    }
    if (_uid.isEmpty) {
      throw const AppException(
          AppErrorKind.unauthorized, 'Please sign in first.');
    }
    try {
      // Owner auto-membership lands via the add_owner_membership trigger.
      final row = await _client
          .from('expense_groups')
          .insert({
            'owner_id': _uid,
            'name': clean,
            'description': description?.trim().isEmpty == true
                ? null
                : description?.trim(),
          })
          .select('id,name,description,owner_id')
          .single();
      final m = Map<String, dynamic>.from(row as Map);
      return ExpenseGroup(
        id: m['id'] as String,
        name: (m['name'] as String?) ?? clean,
        description: m['description'] as String?,
        ownerId: m['owner_id'] as String?,
      );
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<List<GroupMember>> fetchMembers(String groupId) async {
    try {
      final rows = await _client
          .from('group_members')
          .select('group_id,user_id,role')
          .eq('group_id', groupId);
      return (rows as List).map((r) {
        final m = Map<String, dynamic>.from(r as Map);
        return GroupMember(
          groupId: m['group_id'] as String,
          userId: m['user_id'] as String,
          role: (m['role'] as String?) ?? 'member',
        );
      }).toList();
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<void> addMember({
    required String groupId,
    required String userId,
  }) async {
    final clean = userId.trim();
    if (clean.isEmpty) {
      throw const AppException(AppErrorKind.validation,
          'Enter a member user ID.');
    }
    try {
      // Owner/admin gate enforced by the RPC; validation errors surface
      // as friendly copy (already a member, not permitted, bad id).
      await _client.rpc('add_group_member', params: {
        'p_group_id': groupId,
        'p_user_id': clean,
      });
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<SplitExpense> createGroupExpense({
    required String groupId,
    required double totalAmount,
    required String description,
    required List<Map<String, dynamic>> splits,
    String? idempotencyKey,
  }) async {
    try {
      final res = await _client.rpc('create_group_expense', params: {
        'p_group_id': groupId,
        'p_total': totalAmount,
        'p_description': description,
        'p_splits': splits,
        'p_idempotency_key': idempotencyKey,
      });
      final row = Map<String, dynamic>.from(res as Map);
      return SplitExpense(
        id: (row['id'] as String?) ?? '',
        title: description,
        total: totalAmount,
        paidByYou: 0,
        yourShare: 0,
        participants: const [],
      );
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }
}

class SupabaseDebtRepository implements DebtRepository {
  final SupabaseClient _client;
  SupabaseDebtRepository(this._client);

  String get _uid => _client.auth.currentUser?.id ?? '';

  @override
  List<DebtEntry> all() => const [];
  @override
  double owedToYou() => 0;
  @override
  double youOwe() => 0;

  @override
  Future<List<DebtEntry>> fetchAll() async {
    try {
      final rows = await _client
          .from('debts')
          .select()
          .or('creditor_id.eq.$_uid,debtor_id.eq.$_uid')
          .eq('status', 'open')
          .order('created_at', ascending: false)
          .limit(100);
      return (rows as List).map((r) {
        final m = Map<String, dynamic>.from(r as Map);
        final owedToYou = m['creditor_id'] == _uid;
        final other = owedToYou ? m['debtor_id'] : m['creditor_id'];
        return DebtEntry(
          id: m['id'] as String,
          person: 'User ${(other as String).substring(0, 4)}',
          amount: ((m['amount'] as num?) ?? 0).toDouble(),
          owedToYou: owedToYou,
        );
      }).toList();
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }

  @override
  Future<void> settleDebt(String debtId) async {
    try {
      await _client.rpc('settle_debt', params: {'p_debt_id': debtId});
    } catch (e) {
      throw AppException.fromSupabase(e);
    }
  }
}
