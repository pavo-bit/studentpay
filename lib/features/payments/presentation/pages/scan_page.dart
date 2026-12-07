import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/finance/finance_engine.dart';
import '../../../../core/widgets/buttons.dart';
import '../../../../core/widgets/sheets.dart';
import '../../../../core/widgets/states.dart';
import '../../domain/payment_failure.dart';
import '../../domain/payment_kinds.dart';
import '../../domain/payment_service.dart';
import '../payment_scope.dart';
import '../qr_capture_view.dart';
import 'payment_detail_page.dart';

enum _ScanStage { ready, loading, denied, frame, camera }

/// Scan & Pay prototype: permission/loading/error states, QR frame
/// placeholder, and manual payment-ID entry. Never claims real UPI rails.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  _ScanStage _stage = _ScanStage.ready;
  final _idCtrl = TextEditingController();
  String? _error;

  /// Demo merchant QR: recipient identity only — no amounts, no secrets.
  static const _demoQr = QrPayload(
    userId: 'student_canteen',
    displayName: 'Campus Canteen',
    handle: 'canteen@studentpay',
  );

  @override
  void dispose() {
    _idCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(color: AppColors.ink),
        title: Text('Scan & Pay', style: AppTextStyles.sectionTitle()),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: switch (_stage) {
            _ScanStage.ready => _ready(),
            _ScanStage.loading => const Center(
                child: LoadingState(
                  message: 'Starting camera...',
                  subMessage: 'Requesting camera permission.',
                ),
              ),
            _ScanStage.denied => Center(
                child: ErrorStateView(
                  message:
                      'Camera permission is needed to scan. You can still pay with a payment ID.',
                  onRetry: () => setState(() {
                    _error = null;
                    _stage = _ScanStage.camera;
                  }),
                ),
              ),
            _ScanStage.frame => _frame(),
            _ScanStage.camera => _camera(),
          },
        ),
      ),
    );
  }

  Widget _ready() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        PrimaryButton(
            label: 'Scan with camera',
            onPressed: () => setState(() {
                  _error = null;
                  _stage = _ScanStage.camera;
                })),
        TextButton(
          onPressed: _open,
          child: const Text('Use simulated scanner instead',
              style: TextStyle(color: AppColors.secondaryText)),
        ),
        TextButton(
          onPressed: () =>
              setState(() => _stage = _ScanStage.denied),
          child: const Text('Simulate denied permission',
              style: TextStyle(color: AppColors.secondaryText)),
        ),
        const SizedBox(height: 8),
        Text('Or pay with an ID', style: AppTextStyles.cardTitle()),
        const SizedBox(height: 8),
        TextField(
          controller: _idCtrl,
          onChanged: (_) => setState(() {
            _error = null;
          }),
          // Allows full QR URIs (studentpay://pay?v=1&...) as well as
          // plain handles/IDs; resolution validates afterwards.
          inputFormatters: [
            FilteringTextInputFormatter.allow(
                RegExp(r'[a-zA-Z0-9@._\-:/?&=;%+]'))
          ],
          decoration: InputDecoration(
              hintText: 'e.g. canteen@studentpe',
              labelText: 'Payment ID',
              errorText: _error),
        ),
        const SizedBox(height: 12),
        SecondaryButton(
          label: 'Continue',
          onPressed: _idCtrl.text.trim().isEmpty ? null : _payWithId,
        ),
      ],
    );
  }

  /// Live camera capture. The frame yields raw strings only — every
  /// validity decision (malformed, unsupported, malicious, expired,
  /// unknown recipient) happens in [_resolveAndGo], never in the view.
  Widget _camera() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          CameraQrView(
            onCode: _resolveAndGo,
            onGalleryMessage: (msg) {
              if (!mounted) return;
              setState(() => _error = msg);
            },
            onError: (e) {
              if (!mounted) return;
              if (e == QrCaptureError.permissionDenied) {
                setState(() {
                  _error = null;
                  _stage = _ScanStage.denied;
                });
              } else {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text(
                        'Camera unavailable — enter a payment ID instead.')));
                setState(() => _stage = _ScanStage.ready);
              }
            },
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.criticalBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppColors.critical.withValues(alpha: 0.35),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.error_outline_rounded,
                    color: AppColors.critical,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _error!,
                      style: AppTextStyles.secondary().copyWith(
                        color: AppColors.critical,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          SecondaryButton(
            label: 'Enter manually instead',
            onPressed: () => setState(() {
              _error = null;
              _stage = _ScanStage.ready;
            }),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Future<void> _open() async {
    setState(() => _stage = _ScanStage.loading);
    await Future.delayed(const Duration(milliseconds: 1200));
    if (!mounted) return;
    setState(() => _stage = _ScanStage.frame);
  }

  Widget _frame() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 12),
          AspectRatio(
            aspectRatio: 1,
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.scanHeroStart,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Stack(
                children: [
                  const Center(
                    child: Icon(Icons.qr_code_2_rounded,
                        size: 120, color: Colors.white24),
                  ),
                  ...[
                    Alignment.topLeft,
                    Alignment.topRight,
                    Alignment.bottomLeft,
                    Alignment.bottomRight
                  ].map((a) => Align(
                        alignment: a,
                        child: Container(
                          width: 44,
                          height: 44,
                          margin: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            border: Border.all(
                                color: Colors.white, width: 4),
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      )),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text('Point at a ${AppBrand.name} QR code',
              textAlign: TextAlign.center, style: AppTextStyles.secondary()),
          const SizedBox(height: 12),
          PrimaryButton(
            label: 'Simulate successful scan',
            onPressed: () => _resolveAndGo(_demoQr.encode()),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  void _payWithId() {
    _resolveAndGo(_idCtrl.text.trim());
  }

  /// QR is only a recipient-resolution mechanism: decode → validate →
  /// resolve → the common PaymentDetailPage flow (source `qr`).
  /// Returns `true` when navigation occurred, or `false` on validation/lookup
  /// failure so live camera scanning can continue.
  Future<bool> _resolveAndGo(String raw) async {
    final engine = FinanceScope.maybeOf(context);
    final effective = engine ?? FinanceEngine.fromMocks();
    final service = PaymentScope.maybeOf(context) ??
        PaymentService.forEngine(effective);
    // Expired codes fail distinctly from malformed/foreign ones — without
    // trusting anything inside the payload.
    if (QrPayload.isExpiredQr(raw)) {
      setState(() => _error = PaymentFailureMapper
          .forCode(PaymentFailureCode.paymentExpired)
          .message);
      return false;
    }
    final resolved = service.isAuthoritativeBackend
        ? await service.resolveRecipientAuthoritative(raw)
        : service.resolveRecipient(raw);
    if (!mounted) return false;
    if (resolved.recipient == null) {
      setState(() => _error =
          PaymentFailureMapper.forCode(resolved.code!).message);
      return false;
    }
    setState(() => _error = null);
    _goPay(resolved.recipient!, 120);
    return true;
  }

  void _goPay(String merchant, double amount) {
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => PaymentDetailPage(
            merchant: merchant.isEmpty ? 'Merchant' : merchant,
            suggestedAmount: amount,
            source: PaymentSource.qr.value),
      ),
    );
  }
}
