import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pinput/pinput.dart';

import '../theme/app_colors.dart';
import '../theme/app_text_theme.dart';
import 'primary_pill_button.dart';

const otpLength = 6;

/// The 6-digit code UI shared by phone and email verification: pin boxes, verify button,
/// resend countdown, and a "change" link. All networking stays with the caller.
class OtpEntry extends StatefulWidget {
  const OtpEntry({
    super.key,
    required this.onVerify,
    required this.onResend,
    required this.onChange,
    required this.changeLabel,
    this.verifyLabel = 'Verify & Proceed',
    this.busy = false,
    this.initialCooldownSec = 30,
  });

  /// Called with the entered code (the caller shows errors and decides what happens next).
  final Future<void> Function(String code) onVerify;

  /// Resend the code; return true if the server accepted it (restarts the countdown).
  final Future<bool> Function() onResend;
  final VoidCallback onChange;
  final String changeLabel;
  final String verifyLabel;
  final bool busy;
  final int initialCooldownSec;

  @override
  State<OtpEntry> createState() => _OtpEntryState();
}

class _OtpEntryState extends State<OtpEntry> {
  final _pin = TextEditingController();
  Timer? _timer;
  int _remaining = 0;
  bool _resending = false;

  static final _link = AppFont.style(fontSize: 13, color: AppColors.textSecondary);
  static final _countdown = AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primary);
  static final _resend = AppFont.style(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primary);
  static final _muted = AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary);

  @override
  void initState() {
    super.initState();
    _startCountdown(widget.initialCooldownSec);
  }

  void _startCountdown(int seconds) {
    _timer?.cancel();
    setState(() => _remaining = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      if (_remaining <= 1) {
        t.cancel();
        setState(() => _remaining = 0);
      } else {
        setState(() => _remaining--);
      }
    });
  }

  Future<void> _verify() async {
    if (widget.busy) return;
    await widget.onVerify(_pin.text.trim());
  }

  Future<void> _doResend() async {
    if (_remaining > 0 || _resending) return;
    setState(() => _resending = true);
    final ok = await widget.onResend();
    if (!mounted) return;
    setState(() => _resending = false);
    if (ok) {
      _pin.clear();
      _startCountdown(widget.initialCooldownSec);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = PinTheme(
      width: 48,
      height: 56,
      textStyle: AppFont.style(fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.secondary),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Semantics(
              label: 'Enter $otpLength-digit verification code',
              child: Pinput(
                length: otpLength,
                controller: _pin,
                autofocus: true,
                showCursor: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                defaultPinTheme: base,
                focusedPinTheme: base.copyWith(
                  decoration: base.decoration!.copyWith(border: Border.all(color: AppColors.primary, width: 1.5)),
                ),
                submittedPinTheme: base.copyWith(
                  decoration: base.decoration!.copyWith(
                    color: AppColors.primary.withValues(alpha: 0.05),
                    border: Border.all(color: AppColors.primary),
                  ),
                ),
                onCompleted: (_) => _verify(),
              ),
            ),
          ),
        ),
        const SizedBox(height: 32),
        PrimaryPillButton(label: widget.verifyLabel, loading: widget.busy, onPressed: _verify),
        const SizedBox(height: 24),
        Center(
          child: Wrap(
            alignment: WrapAlignment.center,
            children: [
              Text("Didn't receive code? ", style: _link),
              if (_remaining > 0)
                Text('Resend in ${_remaining}s', style: _countdown)
              else
                InkWell(
                  onTap: _doResend,
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                    child: Text(_resending ? 'Sending...' : 'Resend OTP', style: _resend),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Center(child: TextButton(onPressed: widget.onChange, child: Text(widget.changeLabel, style: _muted))),
      ],
    );
  }
}
