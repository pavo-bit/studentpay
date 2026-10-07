import 'package:flutter/material.dart';
import '../../../shared/models.dart';
import '../../../shared/repositories.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../../core/widgets/states.dart';

import '../../domain/payment_failure.dart';
import '../../domain/payment_kinds.dart';
import '../../domain/payment_service.dart';
import '../payment_scope.dart';

/// Request money: select student → amount + reason → review → send
/// request → success. Requests are obligation records created through
/// [PaymentService.createRequest] — no money moves, no balance changes.
class RequestMoneyPage extends StatefulWidget {
  final PaymentService? service;
  const RequestMoneyPage({super.key, this.service});

  @override
  State<RequestMoneyPage> createState() => _RequestMoneyPageState();
}

class _RequestMoneyPageState extends State<RequestMoneyPage> {
  Contact? _to;
  final _amount = TextEditingController(text: '300');
  final _reason = TextEditingController();
  bool _sending = false;
  bool _sent = false;
  String? _requestId;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Request Money', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: _sent ? _success() : _form(),
      ),
    );
  }

  Widget _form() {
    final students = MockDirectory.frequent()
        .where((c) => !['Canteen', 'Mess', 'Hostel'].contains(c.name))
        .toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Text('Select student', style: AppTextStyles.cardTitle()),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: students
                .map((c) => ChoiceChip(
                      label: Text(c.name),
                      selected: _to?.name == c.name,
                      selectedColor: AppColors.primarySoft,
                      onSelected: (_) => setState(() => _to = c),
                    ))
                .toList(),
          ),
          const SizedBox(height: 16),
          AmountInput(controller: _amount, onChanged: (_) => setState(() {})),
          const SizedBox(height: 12),
          TextField(
            controller: _reason,
            maxLength: 80,
            decoration:
                const InputDecoration(labelText: 'Reason (e.g. dinner split)'),
          ),
          const SizedBox(height: 16),
          AppCard(
            color: AppColors.background,
            child: Text(
              _to == null
                  ? 'Pick a student to review your request.'
                  : '${inr(parseAmount(_amount.text))} requested from ${_to!.name}'
                      '${_reason.text.trim().isEmpty ? '' : ' · ${_reason.text.trim()}'}',
              textAlign: TextAlign.center,
              style: AppTextStyles.body(),
            ),
          ),
          const SizedBox(height: 16),
          if (_error != null) ...[
            Text(_error!,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: AppColors.critical,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
          ],
          PrimaryButton(
            label: 'Send request',
            loading: _sending,
            loadingLabel: 'Sending...',
            onPressed:
                (_to == null || parseAmount(_amount.text) <= 0 || _sending)
                    ? null
                    : _send,
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _send() async {
    final engine = FinanceScope.maybeOf(context);
    final effective = engine ?? FinanceEngine.fromMocks();
    final service = widget.service ??
        PaymentScope.maybeOf(context) ??
        PaymentService.forEngine(effective);
    setState(() {
      _sending = true;
      _error = null;
    });
    // Validation + record creation run in the service. Showing progress
    // across an async gap keeps demo timing honest with the other flows.
    await Future.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    final created = service.createRequest(
      recipient: _to?.name ?? '',
      amount: parseAmount(_amount.text),
      reason: _reason.text.trim(),
      from: PaymentSource.requestMoney.value,
    );
    if (!mounted) return;
    if (created.request == null) {
      setState(() {
        _sending = false;
        _error =
            PaymentFailureMapper.forCode(created.code!).message;
      });
      return;
    }
    setState(() {
      _sending = false;
      _sent = true;
      _requestId = created.request!.id;
    });
  }

  Widget _success() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SuccessState(
            title: 'Request sent ✓',
            message:
                '${inr(parseAmount(_amount.text))} requested from ${_to?.name ?? ''}\nNo money moved — this is a request record.',
          ),
          if (_requestId != null) ...[
            const SizedBox(height: 12),
            AppCard(
              color: AppColors.background,
              child: Text('Request ID\n$_requestId',
                  textAlign: TextAlign.center,
                  style: AppTextStyles.body()),
            ),
          ],
          const SizedBox(height: 24),
          PrimaryButton(
              label: 'Done', onPressed: () => Navigator.of(context).pop()),
        ],
      ),
    );
  }
}
