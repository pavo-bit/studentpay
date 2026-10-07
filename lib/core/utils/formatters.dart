String inr(num value) {
  final v = value.round();
  final s = v.toString();
  final buf = StringBuffer();
  // Indian digit grouping: last 3, then groups of 2.
  if (s.length <= 3) return '₹$s';
  final last3 = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.add(rest);
  // parts were inserted in reverse; fix ordering:
  buf.write('₹');
  // Rebuild correctly:
  final head = <String>[];
  var r = s.substring(0, s.length - 3);
  while (r.length > 2) {
    head.insert(0, r.substring(r.length - 2));
    r = r.substring(0, r.length - 2);
  }
  if (r.isNotEmpty) head.insert(0, r);
  buf.write(head.join(','));
  buf.write(',$last3');
  return buf.toString();
}
