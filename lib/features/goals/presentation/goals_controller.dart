import 'package:flutter/foundation.dart';
import '../../../core/sync/connectivity_service.dart';
import '../../shared/models.dart';
import '../../shared/repositories.dart';

/// Goals state. Backend-aware: when [repo] is a Supabase repository,
/// mutations go through the authoritative backend (`savings_goals` +
/// `add_goal_contribution` RPC) and local state mirrors the returned rows.
/// In demo mode (mock repo) the previous in-memory behavior is preserved.
///
/// Offline policy: reads serve current state; writes are blocked with an
/// honest error (never fake success). Balances are never derived in the
/// UI: `current` always comes from the repository (backend row or mock
/// fixture), never computed client-side.
class GoalsController extends ChangeNotifier {
  final GoalRepository repo;
  final ConnectivityService connectivity;
  late List<Goal> _goals;
  bool creating = false;
  bool createdOk = false;
  bool loading = false;
  String? lastError;

  /// True when backed by Supabase (authoritative persistence on).
  bool get isBackend => repo is! MockGoalRepository;

  GoalsController({GoalRepository? repo, ConnectivityService? connectivity})
      : repo = repo ?? const MockGoalRepository(),
        connectivity = connectivity ?? const ConnectivityService() {
    _goals = List.of(this.repo.all());
  }

  List<Goal> get goals => List.unmodifiable(_goals);
  Goal get featured => _goals.first;

  /// Pulls the authoritative goal list (Supabase mode). Demo mode keeps
  /// the in-memory fixtures. Errors are exposed via [lastError], never
  /// thrown into widgets.
  Future<void> refresh() async {
    if (!isBackend) return;
    loading = true;
    lastError = null;
    notifyListeners();
    try {
      _goals = await repo.fetchAll();
    } catch (e) {
      lastError = e.toString();
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> addSavings(String id, double amount, {String? note}) {
    return addSavingsAuthoritative(id, amount, note: note);
  }

  /// Authoritative contribution: RPC validates ownership + amount and
  /// advances `current_amount` atomically. Local state mirrors the
  /// returned row; on backend failure the local list is untouched.
  /// Offline callers get [lastError] set and no state change.
  Future<void> addSavingsAuthoritative(String id, double amount,
      {String? note}) async {
    if (amount <= 0) return;
    if (!isBackend) {
      _addSavingsLocal(id, amount);
      return;
    }
    if (!await connectivity.isOnline()) {
      lastError =
          'You appear to be offline. Reconnect to add savings — nothing was saved.';
      notifyListeners();
      return;
    }
    try {
      final key =
          'goal_${id}_${amount.toStringAsFixed(2)}_${DateTime.now().millisecondsSinceEpoch}';
      final updated =
          await repo.addSavings(goalId: id, amount: amount, note: note, idempotencyKey: key);
      final i = _goals.indexWhere((g) => g.id == id);
      if (i >= 0) {
        _goals[i] = updated;
      } else {
        _goals.add(updated);
      }
      lastError = null;
    } catch (e) {
      lastError = e.toString();
    }
    notifyListeners();
  }

  void _addSavingsLocal(String id, double amount) {
    final i = _goals.indexWhere((g) => g.id == id);
    if (i < 0 || amount <= 0) return;
    final g = _goals[i];
    final next = (g.current + amount).clamp(0, g.target).toDouble();
    _goals[i] = Goal(
      id: g.id,
      name: g.name,
      current: next,
      target: g.target,
      targetDateLabel: g.targetDateLabel,
      iconName: g.iconName,
    );
    notifyListeners();
  }

  Future<void> createGoal({
    required String name,
    required double target,
    String? dateLabel,
    DateTime? targetDate,
    String? category,
  }) async {
    creating = true;
    createdOk = false;
    lastError = null;
    notifyListeners();
    try {
      if (isBackend) {
        if (!await connectivity.isOnline()) {
          throw const _OfflineWrite();
        }
        final goal = await repo.createGoal(
          name: name,
          target: target,
          targetDate: targetDate,
          category: category,
        );
        _goals.add(goal);
      } else {
        await Future.delayed(const Duration(milliseconds: 900));
        _goals.add(Goal(
          id: 'g${DateTime.now().millisecondsSinceEpoch}',
          name: name,
          current: 0,
          target: target,
          targetDateLabel: dateLabel,
        ));
      }
      createdOk = true;
    } catch (e) {
      lastError = e is _OfflineWrite
          ? 'You appear to be offline. Reconnect to create goals — nothing was saved.'
          : e.toString();
      createdOk = false;
    } finally {
      creating = false;
      notifyListeners();
    }
  }

  Future<void> editTarget(String id, double target) async {
    if (target <= 0) return;
    if (!isBackend) {
      _editTargetLocal(id, target);
      return;
    }
    if (!await connectivity.isOnline()) {
      lastError =
          'You appear to be offline. Reconnect to edit goals — nothing was saved.';
      notifyListeners();
      return;
    }
    try {
      final updated = await repo.editTarget(goalId: id, target: target);
      final i = _goals.indexWhere((g) => g.id == id);
      if (i >= 0) _goals[i] = updated;
      lastError = null;
    } catch (e) {
      lastError = e.toString();
    }
    notifyListeners();
  }

  void _editTargetLocal(String id, double target) {
    final i = _goals.indexWhere((g) => g.id == id);
    if (i < 0 || target <= 0) return;
    final g = _goals[i];
    _goals[i] = Goal(
      id: g.id,
      name: g.name,
      current: g.current.clamp(0, target),
      target: target,
      targetDateLabel: g.targetDateLabel,
      iconName: g.iconName,
    );
    notifyListeners();
  }

  void deleteGoal(String id) {
    _deleteGoalLocal(id);
  }

  /// Authoritative delete: backend row first, local mirror after.
  /// Offline callers get [lastError] set and the goal stays put.
  Future<void> deleteGoalAuthoritative(String id) async {
    if (!isBackend) {
      _deleteGoalLocal(id);
      return;
    }
    if (!await connectivity.isOnline()) {
      lastError =
          'You appear to be offline. Reconnect to delete goals — nothing was deleted.';
      notifyListeners();
      return;
    }
    try {
      await repo.deleteGoal(goalId: id);
      _deleteGoalLocal(id);
      lastError = null;
    } catch (e) {
      lastError = e.toString();
    }
    notifyListeners();
  }

  void _deleteGoalLocal(String id) {
    _goals.removeWhere((g) => g.id == id);
    notifyListeners();
  }
}

/// Internal marker for offline-blocked backend writes.
class _OfflineWrite implements Exception {
  const _OfflineWrite();
}
