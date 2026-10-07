import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_text_styles.dart';
import '../../../../core/constants/app_constants.dart';

/// Production QR capture backed by the platform camera.
///
/// Safety contract (spec §11):
/// - The camera frame only ever yields a raw string. Decoding,
///   validation, expiry and recipient resolution all happen in
///   [QrPayload]/[PaymentService] — the view trusts nothing.
/// - Permission denial, unavailable camera and controller errors surface
///   as [QrCaptureError] and the caller falls back to manual entry.
/// - Mounted only from the explicit "Scan with camera" entry point, so
///   widget tests and offline devices never depend on it.
enum QrCaptureError { permissionDenied, unavailable, unknown }

class CameraQrView extends StatefulWidget {
  final ValueChanged<String> onCode;
  final ValueChanged<QrCaptureError> onError;
  const CameraQrView({
    super.key,
    required this.onCode,
    required this.onError,
  });

  @override
  State<CameraQrView> createState() => _CameraQrViewState();
}

class _CameraQrViewState extends State<CameraQrView> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
  );
  bool _handled = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.scanHeroStart,
          borderRadius: BorderRadius.circular(24),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            MobileScanner(
              controller: _controller,
              errorBuilder: (context, error) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  widget.onError(
                    error.errorCode ==
                            MobileScannerErrorCode
                                .permissionDenied
                        ? QrCaptureError.permissionDenied
                        : QrCaptureError.unavailable,
                  );
                });
                return const Center(
                  child: Text(
                    'Camera unavailable',
                    style: TextStyle(color: Colors.white70),
                  ),
                );
              },
              onDetect: (capture) {
                if (_handled) return;
                for (final barcode in capture.barcodes) {
                  final raw = barcode.rawValue;
                  if (raw != null && raw.trim().isNotEmpty) {
                    _handled = true;
                    widget.onCode(raw);
                    return;
                  }
                }
                // Detected frame with no decodable value: ignore and
                // keep scanning rather than failing the session.
              },
            ),
            // Corner guides (decorative frame only).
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
                      border:
                          Border.all(color: Colors.white, width: 4),
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                )),
            Positioned(
              bottom: 12,
              left: 0,
              right: 0,
              child: Text(
                'Point at a ${AppBrand.name} QR code',
                textAlign: TextAlign.center,
                style: AppTextStyles.secondary(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
