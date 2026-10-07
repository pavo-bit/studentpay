import 'package:flutter/material.dart';
import '../../../shared/models.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';

enum SplitTab { pending, completed }

/// Split expense details: per-person shares, remind/settle/edit.
class SplitDetailPage extends StatefulWidget {
  final SplitExpense split;
  const SplitDetailPage({super.key, required this.split});

  @override
  State<SplitDetailPage> createState() => _SplitDetailPageState();
}

class _SplitDetailPageState extends State<SplitDetailPage> {
  late List<SplitParticipant> _people;

  @override
  void initState() {
    super.initState();
    _people = List.of(widget.split.participants);
  }

  double get _pendingTotal => _people
      .where((p) => !p.settled && p.name != 'You')
      .fold<double>(0, (s, p) => s + p.share);

  @override
  Widget build(BuildContext context) {
    final s = widget.split;
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text(s.title, style: AppTextStyles.sectionTitle()),
        actions: [
          TextButton(
            onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                    content: Text('Editing re-opens the split draft.'))),
            child: const Text('Edit',
                style: TextStyle(
                    color: AppColors.primary, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              AppCard(
                color: AppColors.scanHeroStart,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _stat('Total', inr(s.total)),
                    _stat('Your share', inr(s.yourShare)),
                    _stat('To settle', inr(_pendingTotal)),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text('Shares', style: AppTextStyles.sectionTitle()),
              const SizedBox(height: 8),
              ..._people.map((p) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: AppCard(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 20,
                            backgroundColor: AppColors.primarySoft,
                            child: Text(
                                p.name.isNotEmpty ? p.name[0] : '?',
                                style: const TextStyle(
                                    color: AppColors.primary,
                                    fontWeight: FontWeight.w800)),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment:
                                  CrossAxisAlignment.start,
                              children: [
                                Text(p.name,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w700)),
                                Text(
                                    p.settled
                                        ? 'Settled ${inr(p.share)}'
                                        : 'Owes ${inr(p.share)}',
                                    style: AppTextStyles.secondary()),
                              ],
                            ),
                          ),
                          if (p.name != 'You' && !p.settled)
                            TextButton(
                              onPressed: () =>
                                  ScaffoldMessenger.of(context)
                                      .showSnackBar(SnackBar(
                                          content: Text(
                                              'Reminder sent to ${p.name}'))),
                              child: const Text('Remind',
                                  style: TextStyle(
                                      color: AppColors.primary,
                                      fontWeight: FontWeight.w700)),
                            )
                          else
                            Text(
                              p.settled ? 'Paid ✓' : '',
                              style: const TextStyle(
                                  color: AppColors.success,
                                  fontWeight: FontWeight.w700),
                            ),
                        ],
                      ),
                    ),
                  )),
              const SizedBox(height: 8),
              PrimaryButton(
                label: _pendingTotal > 0
                    ? 'Settle ${inr(_pendingTotal)}'
                    : 'All settled ✓',
                onPressed: _pendingTotal > 0 ? _settleAll : null,
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _settleAll() async {
    final ok = await ConfirmDialog.ask(
      context,
      title: 'Mark as settled?',
      message:
          'Confirm ${inr(_pendingTotal)} has been received for "${widget.split.title}". This closes the pending shares.',
      confirmLabel: 'Mark settled',
    );
    if (!ok || !mounted) return;
    setState(() {
      _people = _people
          .map((p) => SplitParticipant(
              name: p.name, share: p.share, settled: true))
          .toList();
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Split settled ✓')));
  }

  Widget _stat(String label, String value) {
    return Column(
      children: [
        Text(label,
            style: const TextStyle(color: Colors.white60, fontSize: 12)),
        const SizedBox(height: 2),
        Text(value,
            style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 16)),
      ],
    );
  }
}
