import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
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
  /// Called when a QR code string is decoded. Returns `true` if the code was
  /// accepted (navigation will occur, stop scanning), or `false` if rejected
  /// so the camera resumes scanning after a brief cooldown.
  final FutureOr<bool> Function(String raw) onCode;
  final ValueChanged<QrCaptureError> onError;
  final ValueChanged<String>? onGalleryMessage;
  const CameraQrView({
    super.key,
    required this.onCode,
    required this.onError,
    this.onGalleryMessage,
  });

  @override
  State<CameraQrView> createState() => _CameraQrViewState();
}

class _CameraQrViewState extends State<CameraQrView> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    facing: CameraFacing.back,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _handled = false;
  DateTime? _cooldownUntil;
  String? _lastRejectedRaw;
  bool _pickingGallery = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleDecoded(String raw) async {
    _handled = true;
    final accepted = await widget.onCode(raw);
    if (!mounted) return;
    if (accepted) {
      return;
    }
    _handled = false;
    _lastRejectedRaw = raw;
    _cooldownUntil = DateTime.now().add(const Duration(milliseconds: 1500));
  }

  Future<void> _scanFromGallery() async {
    if (_pickingGallery || _handled) return;
    setState(() => _pickingGallery = true);
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(source: ImageSource.gallery);
      if (file == null || !mounted) return;
      final capture = await _controller.analyzeImage(file.path);
      if (!mounted) return;
      if (capture != null) {
        for (final barcode in capture.barcodes) {
          final raw = barcode.rawValue;
          if (raw != null && raw.trim().isNotEmpty) {
            _handleDecoded(raw);
            return;
          }
        }
      }
      widget.onGalleryMessage?.call('No QR code found in the selected image.');
    } catch (_) {
      if (!mounted) return;
      widget.onGalleryMessage?.call('Could not read the selected image.');
    } finally {
      if (mounted) setState(() => _pickingGallery = false);
    }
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
                final now = DateTime.now();
                for (final barcode in capture.barcodes) {
                  final raw = barcode.rawValue;
                  if (raw != null && raw.trim().isNotEmpty) {
                    if (_cooldownUntil != null &&
                        now.isBefore(_cooldownUntil!) &&
                        raw == _lastRejectedRaw) {
                      return;
                    }
                    _handleDecoded(raw);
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
              top: 16,
              right: 16,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Scan from gallery',
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black45,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: _pickingGallery ? null : _scanFromGallery,
                    icon: const Icon(Icons.photo_library_outlined),
                  ),
                  const SizedBox(width: 8),
                  ValueListenableBuilder<MobileScannerState>(
                    valueListenable: _controller,
                    builder: (_, state, __) {
                      final torchOn = state.torchState == TorchState.on;
                      return IconButton(
                        tooltip: torchOn ? 'Turn off flash' : 'Turn on flash',
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black45,
                          foregroundColor:
                              torchOn ? Colors.amber : Colors.white,
                        ),
                        onPressed: state.torchState == TorchState.unavailable
                            ? null
                            : () => _controller.toggleTorch(),
                        icon: Icon(
                          torchOn
                              ? Icons.flash_on_rounded
                              : Icons.flash_off_rounded,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            Positioned(
              bottom: 12,
              left: 0,
              right: 0,
              child: Text(
                'Point at a ${AppBrand.name} QR code',
                textAlign: TextAlign.center,
                style: AppTextStyles.secondary().copyWith(color: Colors.white70),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
