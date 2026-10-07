import '../domain/agent_models.dart';
import 'agent_orchestrator.dart';
import 'agent_repository.dart';

/// Production agent repository: registry-backed tools + orchestrator.
///
/// This is the class the shipped app uses. It differs from
/// `MockAgentRepository` in three ways that matter:
///
/// 1. Tools read real repository/engine data through `AgentToolRunner`;
///    there are no hard-coded personas on this path.
/// 2. The turn runs through `AgentOrchestrator`: bounded rounds, structured
///    output, numeric verification and safety verification.
/// 3. An optional `LlmClient` supplies language. When absent or failing the
///    deterministic templates answer — the agent never pretends.
class RegistryAgentRepository extends AgentRepository {
  final AgentOrchestrator orchestrator;

  const RegistryAgentRepository(this.orchestrator);

  @override
  AgentSnapshot snapshot() => orchestrator.snapshot;

  @override
  bool get failNext => false;

  @override
  Future<AgentResponse> respond(
    AgentIntent intent,
    Map<String, String> args,
  ) =>
      orchestrator.respond(intent, args);

  /// Confirmed-write path. Reachable only from a user tap on a confirmation
  /// card — never from model output.
  @override
  Future<String> saveExpense(ExpenseDraft draft) {
    final writer = orchestrator.expenseWriter;
    if (writer == null) {
      throw StateError('no expense writer configured');
    }
    return writer(draft);
  }
}
