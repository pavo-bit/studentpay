import '../../../features/shared/models.dart';

/// Row → model mappers. Single place where Supabase column names are known,
/// so widgets/controllers never embed SQL or column strings.
abstract final class SupabaseMappers {
  static ActivityTxn activityTxnFromRow(Map<String, dynamic> row,
      {required String dayGroup, required String timeLabel}) {
    final amount = (row['amount'] as num).toDouble();
    final direction = (row['direction'] as String?) ?? 'debit';
    final isCredit = direction == 'credit';
    final category = (row['transaction_categories'] is Map)
        ? ((row['transaction_categories'] as Map)['name'] as String? ??
            'Other')
        : (row['category_name'] as String? ?? 'Other');
    return ActivityTxn(
      id: row['id'] as String,
      title: (row['merchant_name'] as String?) ??
          (row['description'] as String? ?? 'Transaction'),
      category: category,
      dayGroup: dayGroup,
      timeLabel: timeLabel,
      amount: isCredit ? amount.abs() : -amount.abs(),
      isCredit: isCredit,
      method: (row['payment_method'] as String?) ?? 'Studentpe',
      reference: (row['reference_id'] as String?) ?? (row['id'] as String),
      balanceAfter: ((row['balance_after'] as num?) ?? 0).toDouble(),
      safeAfter: ((row['safe_spend_after'] as num?) ?? 0).toDouble(),
      status: (row['status'] as String?) ?? 'completed',
    );
  }

  static String dayGroupFor(DateTime createdAt, DateTime now) {
    final day = DateTime(now.year, now.month, now.day);
    final createdDay =
        DateTime(createdAt.year, createdAt.month, createdAt.day);
    final diff = day.difference(createdDay).inDays;
    if (diff <= 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return '${createdAt.day}/${createdAt.month}/${createdAt.year}';
  }

  static String timeLabelFor(DateTime dt) {
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final ap = dt.hour >= 12 ? 'PM' : 'AM';
    return '$h:$m $ap';
  }

  static Goal goalFromRow(Map<String, dynamic> row) {
    final targetDate = row['target_date'] as String?;
    String? label;
    if (targetDate != null) {
      final dt = DateTime.tryParse(targetDate);
      if (dt != null) label = '${_mon(dt.month)} ${dt.day}, ${dt.year}';
    }
    return Goal(
      id: row['id'] as String,
      name: (row['name'] as String?) ?? 'Goal',
      current: ((row['current_amount'] as num?) ?? 0).toDouble(),
      target: ((row['target_amount'] as num?) ?? 0).toDouble(),
      targetDateLabel: label,
      iconName: (row['icon'] as String?) ?? 'savings',
    );
  }

  static DebtEntry debtFromRow(Map<String, dynamic> row, String? myUserId,
      {String personLabel = 'Student'}) {
    final creditor = row['creditor_id'] as String?;
    final owedToYou = creditor == myUserId;
    return DebtEntry(
      id: row['id'] as String,
      person: personLabel,
      amount: ((row['amount'] as num?) ?? 0).toDouble(),
      owedToYou: owedToYou,
    );
  }

  static String _mon(int m) => const [
        '',
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec'
      ][m.clamp(1, 12)];
}
