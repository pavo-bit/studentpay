import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/constants/app_constants.dart';

/// OTP input with auto-advance, backspace handling and paste support.
/// Box count defaults to [AppConstants.otpLength] (4 in demo, 6 for email OTP).
class OtpInput extends StatefulWidget {
  final ValueChanged<String> onChanged;
  final ValueChanged<String>? onCompleted;
  final bool hasError;
  final int length;
  const OtpInput({
    super.key,
    required this.onChanged,
    this.onCompleted,
    this.hasError = false,
    this.length = AppConstants.otpLength,
  });

  @override
  State<OtpInput> createState() => OtpInputState();
}

class OtpInputState extends State<OtpInput> {
  late final List<TextEditingController> _controllers;
  late final List<FocusNode> _nodes;

  @override
  void initState() {
    super.initState();
    _controllers = List.generate(widget.length, (_) => TextEditingController());
    _nodes = List.generate(widget.length, (_) => FocusNode());
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final n in _nodes) {
      n.dispose();
    }
    super.dispose();
  }

  String get code => _controllers.map((c) => c.text).join();

  void clear() {
    for (final c in _controllers) {
      c.clear();
    }
    _nodes.first.requestFocus();
    widget.onChanged('');
  }

  void _emit() {
    widget.onChanged(code);
    if (code.length == widget.length &&
        RegExp(r'^\d+$').hasMatch(code)) {
      widget.onCompleted?.call(code);
    }
  }

  void _onPaste(String pasted) {
    final digits = pasted.replaceAll(RegExp(r'\D'), '');
    for (var i = 0; i < widget.length; i++) {
      _controllers[i].text =
          i < digits.length ? digits[i] : '';
    }
    if (digits.length >= widget.length) {
      _nodes.last.requestFocus();
    } else if (digits.isNotEmpty) {
      _nodes[digits.length.clamp(0, widget.length - 1)]
          .requestFocus();
    }
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    final boxWidth = widget.length > 4 ? 42.0 : 48.0;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: List.generate(widget.length, (i) {
        return SizedBox(
          width: boxWidth,
          height: 56,
          child: KeyboardListener(
            focusNode: FocusNode(),
            onKeyEvent: (event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.backspace &&
                  _controllers[i].text.isEmpty &&
                  i > 0) {
                _nodes[i - 1].requestFocus();
                _controllers[i - 1].clear();
                _emit();
              }
            },
            child: TextField(
              controller: _controllers[i],
              focusNode: _nodes[i],
              textAlign: TextAlign.center,
              keyboardType: TextInputType.number,
              maxLength: 1,
              style: const TextStyle(
                  fontSize: 20, fontWeight: FontWeight.w800),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                counterText: '',
                filled: true,
                fillColor: Colors.white,
                contentPadding: EdgeInsets.zero,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                    color: widget.hasError
                        ? const Color(0xFFE5485D)
                        : const Color(0xFFE9E6F7),
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                    color: widget.hasError
                        ? const Color(0xFFE5485D)
                        : const Color(0xFFE9E6F7),
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                    color: widget.hasError
                        ? const Color(0xFFE5485D)
                        : const Color(0xFF6C5BF5),
                    width: 1.8,
                  ),
                ),
              ),
              onChanged: (v) {
                if (v.length > 1) {
                  // Paste of multiple chars into one box.
                  _onPaste(v);
                  return;
                }
                if (v.isNotEmpty && i < widget.length - 1) {
                  _nodes[i + 1].requestFocus();
                }
                if (v.isEmpty && i > 0) {
                  // keep focus; backspace nav handled by KeyboardListener
                }
                _emit();
              },
            ),
          ),
        );
      }),
    );
  }
}
