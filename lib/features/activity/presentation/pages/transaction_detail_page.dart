import 'package:flutter/material.dart';
import '../../../shared/models.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';

/// Full transaction detail: identity, impact, and actions.
/// Opened from Home recent activity and Activity lists.
class TransactionDetailPage extends StatefulWidget {
  final ActivityTxn txn;
  const TransactionDetailPage({super.key, required this.txn});

  @override
  State<TransactionDetailPage> createState() => _TransactionDetailPageState();
}

class _TransactionDetailPageState extends State<TransactionDetailPage> {
  String? _note;
  late String _category;

  @override
  void initState() {
    super.initState();
    _category = widget.txn.category;
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.txn;
    final engine = FinanceScope.maybeOf(context);
    final impact = engine?.preview(t.amount.abs() * (t.isCredit ? -1 : 1));

    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Transaction', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Center(
                child: CircleAvatar(
                  radius: 30,
                  backgroundColor: AppColors.primarySoft,
                  child: Text(t.title.isNotEmpty ? t.title[0] : '?',
                      style: const TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w800,
                          fontSize: 26)),
                ),
              ),
              const SizedBox(height: 10),
              Text(t.title,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.sectionTitle()),
              Text(
                '${t.isCredit ? '+' : '−'} ${inr(t.amount.abs())}',
                textAlign: TextAlign.center,
                style: AppTextStyles.moneyLarge(
                    color: t.isCredit ? AppColors.success : AppColors.ink),
              ),
              Text(t.subtitle,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.secondary()),
              if (t.status != 'completed') ...[
                const SizedBox(height: 8),
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 4),
                    decoration: BoxDecoration(
                      color: t.status == 'pending'
                          ? AppColors.warningBg
                          : AppColors.criticalBg,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      t.status.toUpperCase(),
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: t.status == 'pending'
                              ? AppColors.warning
                              : AppColors.critical),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              AppCard(
                color: AppColors.background,
                child: Column(
                  children: [
                    _kv('Category', _category),
                    _kv('Date / time', '${t.dayGroup}, ${t.timeLabel}'),
                    _kv('Payment method', t.method),
                    _kv('Reference', t.reference),
                    _kv('Status', t.status),
                    _kv('Balance after payment', inr(t.balanceAfter)),
                    if (_note != null) _kv('Note', _note!),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text('Financial impact', style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 8),
              AppCard(
                child: Column(
                  children: [
                    _kv('Safe-to-spend',
                        '${inr(t.safeAfter)}${impact != null ? ' → ${inr(impact.afterSafe)}' : ''}'),
                    _kv('Balance after', inr(t.balanceAfter)),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: SecondaryButton(
                        label: 'Categorize', onPressed: _pickCategory),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SecondaryButton(
                        label: _note == null ? 'Add note' : 'Edit note',
                        onPressed: _editNote),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: SecondaryButton(
                      label: 'Split',
                      onPressed: () => ScaffoldMessenger.of(context)
                          .showSnackBar(const SnackBar(
                              content: Text(
                                  'Open the Splits tab to share this expense.'))),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SecondaryButton(
                      label: 'Report issue',
                      onPressed: () => ScaffoldMessenger.of(context)
                          .showSnackBar(const SnackBar(
                              content: Text(
                                  'Thanks — our team will review this transaction.'))),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  void _pickCategory() {
    const cats = [
      'Food', 'Transport', 'Shopping', 'Education',
      'Utilities', 'Entertainment', 'Health', 'Other'
    ];
    showAppSheet(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          const SizedBox(height: 12),
          Text('Choose category',
              textAlign: TextAlign.center,
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 12),
          ...cats.map((c) => ListTile(
                title: Text(c),
                trailing: c == _category
                    ? const Icon(Icons.check_rounded,
                        color: AppColors.primary)
                    : null,
                onTap: () {
                  setState(() => _category = c);
                  Navigator.of(context).pop();
                },
              )),
        ],
      ),
    );
  }

  void _editNote() {
    final ctrl = TextEditingController(text: _note ?? '');
    showAppSheet(
      context,
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHandle(),
          const SizedBox(height: 12),
          Text('Add note',
              textAlign: TextAlign.center,
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 12),
          TextField(
            controller: ctrl,
            maxLength: 120,
            decoration:
                const InputDecoration(hintText: 'e.g. Lunch with Rahul'),
          ),
          const SizedBox(height: 12),
          PrimaryButton(
            label: 'Save note',
            onPressed: () {
              setState(() => _note =
                  ctrl.text.trim().isEmpty ? null : ctrl.text.trim());
              Navigator.of(context).pop();
            },
          ),
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(k, style: AppTextStyles.secondary()),
            const SizedBox(width: 12),
            Expanded(
              child: Text(v,
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
}
