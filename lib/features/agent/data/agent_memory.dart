// Bounded, structured agent memory.
//
// Stores only user-approved, useful facts — never raw conversation. Financial
// figures are deliberately NOT retained: they go stale, and a stale number
// in memory is a hallucination waiting to happen. Amounts stay in the
// authoritative engine and are re-read on every turn.

/// Categories of retained fact. Each has an explicit retention rule.
enum MemoryKind {
  /// How the student likes the agent to speak (e.g. Hinglish).
  communicationPreference,

  /// Stable recurring context (allowance day, living situation).
  recurringPreference,

  /// A goal the user asked the agent to keep in mind.
  activeGoal,

  /// A commitment the user explicitly asked the agent to remember.
  recurringCommitment,
}

extension MemoryKindX on MemoryKind {
  /// Only user-approved facts are stored. Nothing is captured implicitly.
  bool get requiresUserApproval => true;

  /// Whether the fact must be purged when AI features are switched off.
  bool get purgedByMasterSwitch => true;

  String get label => switch (this) {
        MemoryKind.communicationPreference => 'Communication',
        MemoryKind.recurringPreference => 'Recurring preference',
        MemoryKind.activeGoal => 'Goal',
        MemoryKind.recurringCommitment => 'Commitment',
      };
}

/// One retained fact. Deliberately free of money fields.
class AgentMemoryEntry {
  final String id;
  final MemoryKind kind;
  final String value;
  final DateTime createdAt;

  const AgentMemoryEntry({
    required this.id,
    required this.kind,
    required this.value,
    required this.createdAt,
  });

  Map<String, Object?> toJson() => {
        'id': id,
        'kind': kind.name,
        'value': value,
        'createdAt': createdAt.toIso8601String(),
      };
}

/// Bounded in-memory store for the session.
///
/// Limits are enforced on insert, so memory cannot grow without bound. No
/// persistence and no conversation text: clearing is total and cheap.
class AgentMemory {
  static const int maxEntries = 12;

  final List<AgentMemoryEntry> _entries = [];
  int _seq = 0;

  /// Explicit user/agent opt-out honored by every read.
  bool _enabled = true;

  bool get enabled => _enabled;
  int get length => _entries.length;
  List<AgentMemoryEntry> get entries => List.unmodifiable(_entries);

  /// Master switch. Disabling immediately hides and purges entries.
  void setEnabled(bool value) {
    _enabled = value;
    if (!value) clear();
  }

  /// Adds a fact. Returns false when disabled, at capacity, or duplicate.
  bool remember(MemoryKind kind, String value, {DateTime? now}) {
    if (!_enabled) return false;
    final v = value.trim();
    if (v.isEmpty) return false;
    final exists = _entries.any(
        (e) => e.kind == kind && e.value.toLowerCase() == v.toLowerCase());
    if (exists) return false;
    if (_entries.length >= maxEntries) {
      // Evict the oldest entry of the same kind, else the oldest overall.
      final sameKind = _entries.where((e) => e.kind == kind).toList();
      if (sameKind.isNotEmpty) {
        _entries.remove(sameKind.first);
      } else {
        _entries.remove(_entries.first);
      }
    }
    _seq++;
    _entries.add(AgentMemoryEntry(
      id: 'mem_$_seq',
      kind: kind,
      value: v,
      createdAt: now ?? DateTime.now(),
    ));
    return true;
  }

  List<AgentMemoryEntry> byKind(MemoryKind kind) =>
      _entries.where((e) => e.kind == kind).toList();

  /// Minimal prompt block. Never includes amounts or identifiers.
  String toPromptBlock() {
    if (!_enabled || _entries.isEmpty) return '';
    final grouped = <MemoryKind, List<AgentMemoryEntry>>{};
    for (final e in _entries) {
      grouped.putIfAbsent(e.kind, () => []).add(e);
    }
    final buf = StringBuffer('APPROVED_MEMORY (student-set facts):\n');
    grouped.forEach((kind, items) {
      buf.write('  ${kind.label}: ');
      buf.writeln(items.map((e) => e.value).join('; '));
    });
    return buf.toString();
  }

  /// Total deletion (privacy: "delete memory").
  void clear() => _entries.clear();

  /// Removes one entry by id.
  bool forget(String id) {
    final before = _entries.length;
    _entries.removeWhere((e) => e.id == id);
    return _entries.length < before;
  }

  /// Structured snapshot for diagnostics/UI.
  List<Map<String, Object?>> snapshot() =>
      _entries.map((e) => e.toJson()).toList();
}

/// Derives memory candidates from an explicit user statement.
///
/// Only unambiguous, user-stated preferences qualify — the agent never
/// infers a fact the student did not say, and never stores a figure.
abstract final class MemoryExtractor {
  /// Records the communication preference when the student asks for it.
  /// Returns true when something was stored.
  static bool capture(AgentMemory memory, String userText) {
    final t = userText.toLowerCase();

    if (t.contains('hinglish') &&
        (t.contains('speak') ||
            t.contains('talk') ||
            t.contains('reply') ||
            t.contains('answer'))) {
      return memory.remember(
          MemoryKind.communicationPreference, 'prefers Hinglish replies');
    }
    if (t.contains('speak english') ||
        t.contains('reply in english') ||
        t.contains('talk in english')) {
      return memory.remember(
          MemoryKind.communicationPreference, 'prefers English replies');
    }
    if (t.contains('remember') && t.contains('allowance')) {
      // Retain the day, never the amount.
      final day = RegExp(r'(\d{1,2})\s*(?:st|nd|rd|th)?').firstMatch(t);
      if (day != null) {
        final d = int.tryParse(day.group(1)!);
        if (d != null && d >= 1 && d <= 28) {
          return memory.remember(MemoryKind.recurringPreference,
              'allowance arrives on day $d of each month');
        }
      }
    }
    if (t.contains('remember') && (t.contains('goal') || t.contains('target'))) {
      final named = RegExp(r'remember (?:that )?my ([a-z ]{3,24}?) goal',
              caseSensitive: false)
          .firstMatch(t);
      final label = named?.group(1)?.trim();
      return memory.remember(
          MemoryKind.activeGoal, label == null ? 'has an active goal' : '$label goal');
    }
    if (t.contains('every month') &&
        (t.contains('rent') ||
            t.contains('hostel') ||
            t.contains('subscription') ||
            t.contains('recharge'))) {
      return memory.remember(MemoryKind.recurringCommitment,
          'has a monthly recurring commitment');
    }
    return false;
  }
}
