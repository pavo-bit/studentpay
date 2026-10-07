// Numeric verifier: the grounding gate for every figure the model speaks.
//
// The placeholder mechanism alone is insufficient — a model can simply type
// "₹2,000" instead of using a placeholder. This scanner walks the final text,
// extracts every currency/number token, and requires each one to be
// independently supported by a trusted tool result. Anything unsupported
// fails the response and the deterministic engine copy stands.

import '../tools/agent_tool_result.dart';

class NumericVerdict {
  final bool grounded;

  /// Numbers found in the text that no tool supports.
  final List<String> unsupported;

  /// Numbers matched to tool evidence (for trace/diagnostics).
  final List<String> supported;

  final String? reason;

  const NumericVerdict.grounded(this.supported)
      : grounded = true,
        unsupported = const [],
        reason = null;

  const NumericVerdict.rejected(this.unsupported, this.reason)
      : grounded = false,
        supported = const [];
}

/// Scans model text for financial figures and checks each against evidence.
abstract final class NumericVerifier {
  /// Matches ₹500, rs 500, Rs. 1,200, and bare grouped numbers like 1,200.
  /// Deliberately narrow: years, percentages and small ordinals are handled
  /// by [isExempt] so ordinary prose does not fail verification.
  static final _currency =
      RegExp(r'(?:₹|rs\.?\s*|inr\s*)\s?(\d[\d,]*(?:\.\d+)?)', caseSensitive: false);
  static final _plainNumber = RegExp(r'(?<![\w.])(\d[\d,]{2,}(?:\.\d+)?)(?![\w])');

  /// Non-financial numbers that are legitimately authored by language.
  /// Years and percentages are facts about the calendar, not about money;
  /// counts like "2 people" are derived from the response's own typed list.
  static final _yearLike = RegExp(r'^(19|20)\d{2}$');
  static final _percentLike = RegExp(r'^\d{1,3}(\.\d+)?%$');

  /// Normalizes a number token to a comparable form: strips grouping and
  /// currency decoration, keeps decimals.
  static String normalize(String raw) {
    var s = raw.trim();
    s = s.replaceAll(RegExp(r'(?:₹|rs\.?|inr)', caseSensitive: false), '');
    s = s.replaceAll(',', '').trim();
    // Preserve precision so 233.5 never matches 233.
    return s;
  }

  /// True when a number token needs no tool backing.
  static bool isExempt(String token) {
    final n = normalize(token);
    if (n.isEmpty) return true;
    if (_yearLike.hasMatch(n)) return true; // 2026, 2030
    if (_percentLike.hasMatch(token)) return true; // 65% of spend
    final asInt = int.tryParse(n);
    if (asInt != null && asInt < 100) {
      // Small integers: ordinals, day counts, participant counts.
      return true;
    }
    return false;
  }

  /// Collects the set of numbers that tool results legitimately support.
  ///
  /// [results] are the envelopes from the tool loop. Only successful results
  /// with authoritative/derived confidence contribute — a user-stated or
  /// routing value can never authorize a financial claim.
  static Set<String> trustedNumbers(Iterable<ToolResult<Object?>> results) {
    final out = <String>{};
    for (final r in results) {
      if (!r.carriesFinancialTruth) continue;
      _collect(r.data, out);
    }
    return out;
  }

  static void _collect(Object? node, Set<String> out) {
    if (node == null) return;
    if (node is num) {
      out.add(_norm(node.toDouble()));
      // Simulated results are frequently quoted rounded to whole rupees.
      out.add(_norm(node.toDouble().roundToDouble()));
      return;
    }
    if (node is Map) {
      for (final v in node.values) {
        _collect(v, out);
      }
      return;
    }
    if (node is Iterable) {
      for (final v in node) {
        _collect(v, out);
      }
    }
  }

  static String _norm(double d) {
    if (d == d.roundToDouble()) return d.toStringAsFixed(0);
    return d
        .toStringAsFixed(2)
        .replaceAll(RegExp(r'0+$'), '')
        .replaceAll(RegExp(r'\.$'), '');
  }

  /// Verifies [headline] + [text] against [trusted].
  static NumericVerdict verify({
    required String headline,
    required String text,
    required Set<String> trusted,
  }) {
    final combined = '$headline\n$text';
    final found = <String>[];
    for (final m in _currency.allMatches(combined)) {
      found.add(m.group(1)!);
    }
    for (final m in _plainNumber.allMatches(combined)) {
      found.add(m.group(1)!);
    }
    if (found.isEmpty) {
      return NumericVerdict.grounded(const []);
    }

    final supported = <String>[];
    final unsupported = <String>[];
    for (final raw in found) {
      final token = normalize(raw);
      if (isExempt(raw)) continue;
      final candidates = {token, _norm(double.tryParse(token) ?? 0)};
      final rounded = double.tryParse(token);
      if (rounded != null) {
        candidates.add(_norm(rounded.roundToDouble()));
      }
      if (candidates.any((c) => c.isNotEmpty && trusted.contains(c))) {
        supported.add(raw);
      } else {
        unsupported.add(raw);
      }
    }

    if (unsupported.isEmpty) {
      return NumericVerdict.grounded(List.unmodifiable(supported));
    }
    return NumericVerdict.rejected(
      List.unmodifiable(unsupported),
      'unsupported figures: ${unsupported.join(', ')}',
    );
  }
}
