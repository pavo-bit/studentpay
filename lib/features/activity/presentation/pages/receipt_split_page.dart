import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../../core/widgets/states.dart';

enum _ReceiptStage { upload, processing, review, done }

/// Receipt splitting: upload → processing → detected items → assign people
/// → review shares → confirm. Deterministic prototype (no OCR service).
class ReceiptSplitPage extends StatefulWidget {
  const ReceiptSplitPage({super.key});

  @override
  State<ReceiptSplitPage> createState() => _ReceiptSplitPageState();
}

class _ReceiptSplitPageState extends State<ReceiptSplitPage> {
  _ReceiptStage _stage = _ReceiptStage.upload;
  final List<({String item, double price, String owner})> _items = [
    (item: 'Biryani', price: 120, owner: 'You'),
    (item: 'Pizza', price: 450, owner: 'Rahul'),
    (item: 'Drinks', price: 180, owner: 'Amit'),
  ];
  static const people = ['You', 'Rahul', 'Amit'];

  double get _yourShare => _items
      .where((e) => e.owner == 'You')
      .fold<double>(0, (s, e) => s + e.price);
  double get _total =>
      _items.fold<double>(0, (s, e) => s + e.price);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Split Receipt', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: switch (_stage) {
            _ReceiptStage.upload => _upload(),
            _ReceiptStage.processing => const Center(
                child: LoadingState(
                  message: 'Reading your receipt...',
                  subMessage: 'Detecting items and prices.',
                ),
              ),
            _ReceiptStage.review => _review(),
            _ReceiptStage.done => _done(),
          },
        ),
      ),
    );
  }

  Widget _upload() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        AppCard(
          onTap: _simulateScan,
          child: const Column(
            children: [
              Icon(Icons.receipt_long_rounded,
                  size: 48, color: AppColors.primary),
              SizedBox(height: 10),
              Text('Upload or scan a receipt',
                  style: TextStyle(fontWeight: FontWeight.w800)),
              SizedBox(height: 4),
              Text('Take a photo or pick from gallery',
                  style: TextStyle(color: AppColors.secondaryText)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SecondaryButton(label: 'Use demo receipt', onPressed: _simulateScan),
      ],
    );
  }

  Future<void> _simulateScan() async {
    setState(() => _stage = _ReceiptStage.processing);
    await Future.delayed(const Duration(milliseconds: 1600));
    if (!mounted) return;
    setState(() => _stage = _ReceiptStage.review);
  }

  Widget _review() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          Text('Assign each item',
              style: AppTextStyles.sectionTitle()),
          const SizedBox(height: 8),
          ..._items.indexed.map((e) {
            final i = e.$1;
            final it = e.$2;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AppCard(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(it.item,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700)),
                          Text(inr(it.price),
                              style: AppTextStyles.secondary()),
                        ],
                      ),
                    ),
                    DropdownButton<String>(
                      value: it.owner,
                      items: people
                          .map((p) => DropdownMenuItem(
                              value: p, child: Text(p)))
                          .toList(),
                      onChanged: (v) {
                        if (v == null) return;
                        setState(() => _items[i] =
                            (item: it.item, price: it.price, owner: v));
                      },
                    ),
                  ],
                ),
              ),
            );
          }),
          AppCard(
            color: AppColors.scanHeroStart,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Your share',
                    style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700)),
                Text(inr(_yourShare),
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 20)),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text('Total ${inr(_total)} across ${_items.length} items',
              textAlign: TextAlign.center,
              style: AppTextStyles.caption()),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SecondaryButton(
                    label: 'Edit', onPressed: _simulateScan),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PrimaryButton(
                    label: 'Confirm split', onPressed: _confirm),
              ),
            ],
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Future<void> _confirm() async {
    final ok = await ConfirmDialog.ask(
      context,
      title: 'Confirm split?',
      message:
          'Your share is ${inr(_yourShare)} of ${inr(_total)}. Rahul and Amit will be notified of their shares.',
      confirmLabel: 'Confirm split',
    );
    if (!ok || !mounted) return;
    setState(() => _stage = _ReceiptStage.done);
  }

  Widget _done() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SuccessState(
          title: 'Draft ready ✓',
          message:
              'Your share ${inr(_yourShare)} · Rahul ${inr(450)} · Amit ${inr(180)}\nPost it in a group to persist it.',
        ),
        const SizedBox(height: 24),
        PrimaryButton(
          label: 'Back to Splits',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
