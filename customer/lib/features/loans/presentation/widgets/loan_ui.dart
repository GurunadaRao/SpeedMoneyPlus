import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/widgets/app_state_view.dart';
import '../../../../core/widgets/otp_entry.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../domain/loan_journey.dart';
import '../../domain/loan_models.dart';

/// The loan screens' visual language: quiet surfaces, one accent colour, generous spacing, figures that line up.
abstract final class LoanStyle {
  static const line = Color(0xFFE6EBF1);
  static const radius = 20.0;
  static const pagePadding = EdgeInsets.fromLTRB(20, 8, 20, 24);

  static final title = AppFont.style(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.3);
  static final heading = AppFont.style(fontSize: 16, fontWeight: FontWeight.w700);
  static final body = AppFont.style(fontSize: 14, color: AppColors.textSecondary, height: 1.4);
  static final label = AppFont.style(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.textMuted);
  static final value = AppFont.style(fontSize: 14, fontWeight: FontWeight.w600);
  static final overline = AppFont.style(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 0.6);

  static TextStyle figure(double size, {Color color = AppColors.textPrimary, FontWeight weight = FontWeight.w800}) =>
      AppFont.style(fontSize: size, fontWeight: weight, color: color, letterSpacing: -0.5).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

/// A full-screen step in a flow: back button, title, optional subtitle, scrolling body, and a pinned action area.
class FlowScaffold extends StatelessWidget {
  const FlowScaffold({super.key, required this.title, required this.children, this.subtitle, this.bottom, this.onBack, this.trailing});

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final Widget? bottom;
  final VoidCallback? onBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.background,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(LucideIcons.arrowLeft, size: 22),
            onPressed: onBack ?? () => context.canPop() ? context.pop() : context.go('/loans'),
          ),
          actions: [?trailing, const SizedBox(width: 8)],
        ),
        body: SafeArea(
          top: false,
          child: Column(children: [
            Expanded(
              child: ListView(padding: LoanStyle.pagePadding, children: [
                Text(title, style: LoanStyle.title),
                if (subtitle != null) ...[const SizedBox(height: 6), Text(subtitle!, style: LoanStyle.body)],
                const SizedBox(height: 20),
                ...children,
              ]),
            ),
            if (bottom != null)
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                decoration: const BoxDecoration(color: AppColors.surface, border: Border(top: BorderSide(color: LoanStyle.line))),
                child: bottom,
              ),
          ]),
        ),
      );
}

/// A white surface with a hairline border. Every grouped block of content sits on one.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(20), this.onTap, this.color = AppColors.surface, this.borderColor = LoanStyle.line});

  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;
  final Color color;
  final Color borderColor;

  @override
  Widget build(BuildContext context) => Material(
        color: color,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(LoanStyle.radius), side: BorderSide(color: borderColor)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: Padding(padding: padding, child: child)),
      );
}

/// A small section heading above a panel.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
        child: Row(children: [Expanded(child: Text(text.toUpperCase(), style: LoanStyle.overline)), ?trailing]),
      );
}

/// Label on the left, value on the right.
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key, this.emphasize = false, this.valueColor});
  final String label;
  final String value;
  final bool emphasize;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(label, style: emphasize ? LoanStyle.value : LoanStyle.label)),
          const SizedBox(width: 16),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: (emphasize ? LoanStyle.figure(16, weight: FontWeight.w800) : LoanStyle.value.copyWith(fontFeatures: const [FontFeature.tabularFigures()]))
                  .copyWith(color: valueColor),
            ),
          ),
        ]),
      );
}

class HairlineDivider extends StatelessWidget {
  const HairlineDivider({super.key});
  @override
  Widget build(BuildContext context) => const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Divider(height: 1, color: LoanStyle.line));
}

enum Tone { positive, info, warning, negative, neutral }

extension ToneColors on Tone {
  Color get fg => switch (this) {
        Tone.positive => const Color(0xFF047857),
        Tone.info => const Color(0xFF1D4ED8),
        Tone.warning => const Color(0xFFB45309),
        Tone.negative => const Color(0xFFB91C1C),
        Tone.neutral => AppColors.textSecondary,
      };
  Color get bg => switch (this) {
        Tone.positive => const Color(0xFFE7F7F0),
        Tone.info => const Color(0xFFEAF1FE),
        Tone.warning => const Color(0xFFFEF4E6),
        Tone.negative => const Color(0xFFFDECEC),
        Tone.neutral => const Color(0xFFF1F5F9),
      };
}

Tone toneForStatus(LoanStatus s) => switch (s) {
      LoanStatus.active => Tone.positive,
      LoanStatus.approved => Tone.info,
      LoanStatus.underReview => Tone.warning,
      LoanStatus.rejected => Tone.negative,
      LoanStatus.closed || LoanStatus.cancelled => Tone.neutral,
    };

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.text, {super.key, this.tone = Tone.neutral});
  StatusBadge.loan(LoanStatus s, {super.key})
      : text = s.label,
        tone = toneForStatus(s);

  final String text;
  final Tone tone;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: tone.bg, borderRadius: BorderRadius.circular(99)),
        child: Text(text, style: AppFont.style(fontSize: 12, fontWeight: FontWeight.w700, color: tone.fg)),
      );
}

/// A tinted message block: something to know or act on.
class Notice extends StatelessWidget {
  const Notice({super.key, required this.title, this.message, this.tone = Tone.info, this.icon, this.action});
  final String title;
  final String? message;
  final Tone tone;
  final IconData? icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: tone.bg, borderRadius: BorderRadius.circular(16)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon ?? LucideIcons.info, size: 20, color: tone.fg),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: AppFont.style(fontSize: 14, fontWeight: FontWeight.w700, color: tone.fg)),
              if (message != null) ...[const SizedBox(height: 3), Text(message!, style: AppFont.style(fontSize: 13, color: AppColors.textSecondary, height: 1.4))],
              if (action != null) ...[const SizedBox(height: 10), action!],
            ]),
          ),
        ]),
      );
}

/// Six milestones from application to payout, as a thin segmented track with the current label.
class JourneyTracker extends StatelessWidget {
  const JourneyTracker({super.key, required this.done, this.halted = false});
  final int done;
  final bool halted;

  @override
  Widget build(BuildContext context) {
    const steps = Milestone.values;
    final current = done >= steps.length ? null : steps[done];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        for (var i = 0; i < steps.length; i++) ...[
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              height: 6,
              decoration: BoxDecoration(
                color: i < done ? (halted ? AppColors.textMuted : AppColors.primary) : (i == done && !halted ? AppColors.primaryContainer : LoanStyle.line),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
          if (i < steps.length - 1) const SizedBox(width: 4),
        ],
      ]),
      const SizedBox(height: 10),
      Text(current == null ? 'All steps complete' : 'Step ${done + 1} of ${steps.length} · ${current.label}', style: LoanStyle.label),
    ]);
  }
}

/// A selectable card (tenure tier, repayment option, employment type).
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({super.key, required this.selected, required this.onTap, required this.title, this.subtitle, this.trailing});
  final bool selected;
  final VoidCallback onTap;
  final String title;
  final String? subtitle;
  final String? trailing;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        button: true,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            color: selected ? AppColors.primarySubtle : AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: selected ? AppColors.primary : LoanStyle.line, width: selected ? 1.6 : 1),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, style: AppFont.style(fontSize: 15, fontWeight: FontWeight.w700)),
                      if (subtitle != null) ...[const SizedBox(height: 2), Text(subtitle!, style: LoanStyle.label)],
                    ]),
                  ),
                  if (trailing != null) Text(trailing!, style: LoanStyle.figure(15, weight: FontWeight.w700)),
                  const SizedBox(width: 10),
                  Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, size: 20, color: selected ? AppColors.primary : AppColors.border),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// A labelled text field in the loan style.
/// Upper-cases letters as they are typed (PAN), whatever the keyboard does: some keyboards ignore
/// TextCapitalization.characters.
class UpperCaseFormatter extends TextInputFormatter {
  const UpperCaseFormatter();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.copyWith(text: newValue.text.toUpperCase());
}

class LoanField extends StatelessWidget {
  const LoanField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.helper,
    this.error,
    this.keyboardType,
    this.inputFormatters,
    this.textCapitalization = TextCapitalization.none,
    this.prefixText,
    this.maxLines = 1,
    this.onChanged,
    this.suffix,
    this.enabled = true,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final String? helper;
  final String? error;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final TextCapitalization textCapitalization;
  final String? prefixText;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  final Widget? suffix;
  final bool enabled;

  static OutlineInputBorder _border(Color c, [double w = 1]) => OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: w));

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
          const SizedBox(height: 8),
          TextField(
            controller: controller,
            enabled: enabled,
            keyboardType: keyboardType,
            inputFormatters: inputFormatters,
            textCapitalization: textCapitalization,
            maxLines: maxLines,
            onChanged: onChanged,
            style: AppFont.style(fontSize: 15, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: AppFont.style(fontSize: 15, color: AppColors.textMuted.withValues(alpha: 0.7)),
              prefixText: prefixText,
              prefixStyle: AppFont.style(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textMuted),
              suffixIcon: suffix,
              errorText: error,
              helperText: error == null ? helper : null,
              helperMaxLines: 2,
              filled: true,
              fillColor: enabled ? AppColors.surface : AppColors.surfaceContainerLow,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              border: _border(LoanStyle.line),
              enabledBorder: _border(LoanStyle.line),
              disabledBorder: _border(LoanStyle.line),
              focusedBorder: _border(AppColors.primary, 1.6),
              errorBorder: _border(AppColors.error),
              focusedErrorBorder: _border(AppColors.error, 1.6),
            ),
          ),
        ]),
      );
}

/// Loading / error / data for an async value, with a quiet retry.
class AsyncBody<T> extends StatelessWidget {
  const AsyncBody({super.key, required this.value, required this.data, required this.onRetry});
  final AsyncValue<T> value;
  final Widget Function(T data) data;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => value.when(
        data: data,
        loading: () => const Center(child: Padding(padding: EdgeInsets.all(48), child: CircularProgressIndicator(color: AppColors.primary, strokeWidth: 2.5))),
        error: (e, _) {
          final isOffline = e is ApiException && (e.status == 0 || e.code == 'NETWORK');
          return EmptyState(
            icon: isOffline ? LucideIcons.wifiOff : LucideIcons.circleAlert,
            kind: isOffline ? AppStateKind.offline : AppStateKind.error,
            title: isOffline ? 'No internet connection' : 'Couldn’t load this',
            message: e is ApiException ? e.message : 'Please check your connection and try again.',
            action: SecondaryPillButton(label: 'Try again', onPressed: onRetry),
          );
        },
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
    this.kind = AppStateKind.empty,
    this.compact = false,
  });
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;
  final AppStateKind kind;
  final bool compact;

  @override
  Widget build(BuildContext context) => AppStateView(
        kind: kind,
        fallbackIcon: icon,
        title: title,
        message: message,
        action: action,
        compact: compact,
      );
}

/// Bottom sheet that collects a 6-digit code (reusing the app's [OtpEntry]). [onVerify] throws [ApiException] on a
/// wrong code; the message is shown in the sheet. Resolves to true once the code is accepted.
Future<bool> showOtpSheet(
  BuildContext context, {
  required String title,
  required String message,
  required Future<void> Function(String code) onVerify,
  required Future<void> Function() onResend,
  String verifyLabel = 'Verify',
}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (context) => _OtpSheet(title: title, message: message, onVerify: onVerify, onResend: onResend, verifyLabel: verifyLabel),
  );
  return ok ?? false;
}

class _OtpSheet extends StatefulWidget {
  const _OtpSheet({required this.title, required this.message, required this.onVerify, required this.onResend, required this.verifyLabel});
  final String title;
  final String message;
  final Future<void> Function(String code) onVerify;
  final Future<void> Function() onResend;
  final String verifyLabel;

  @override
  State<_OtpSheet> createState() => _OtpSheetState();
}

class _OtpSheetState extends State<_OtpSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _verify(String code) async {
    if (code.length != otpLength) return setState(() => _error = 'Enter the $otpLength-digit code.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onVerify(code);
      if (mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _resend() async {
    try {
      await widget.onResend();
      return true;
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      return false;
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(24, 24, 24, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.title, style: LoanStyle.heading.copyWith(fontSize: 18)),
            const SizedBox(height: 6),
            Text(widget.message, style: LoanStyle.body),
            const SizedBox(height: 24),
            OtpEntry(
              onVerify: _verify,
              onResend: _resend,
              onChange: () => Navigator.pop(context, false),
              changeLabel: 'Cancel',
              verifyLabel: widget.verifyLabel,
              busy: _busy,
            ),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, textAlign: TextAlign.center, style: AppFont.style(fontSize: 13, color: AppColors.error))),
          ]),
        ),
      );
}

/// Bottom-sheet confirm in the loan style. Resolves to true only when the customer confirms.
Future<bool> confirmSheet(BuildContext context, {required String title, required String message, required String confirmLabel, bool destructive = false}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: LoanStyle.heading.copyWith(fontSize: 18)),
          const SizedBox(height: 8),
          Text(message, style: LoanStyle.body),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: destructive ? AppColors.error : AppColors.primary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppColors.radiusPill)),
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirmLabel, style: AppFont.style(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white)),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now'))),
        ]),
      ),
    ),
  );
  return ok ?? false;
}
