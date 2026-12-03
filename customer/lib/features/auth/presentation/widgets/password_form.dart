import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/validation/password_rules.dart';
import '../../../../core/widgets/pill_field.dart';
import '../../../../core/widgets/primary_pill_button.dart';

/// New password, then (on its own screen) the confirmation. Step 1 shows a live rule checklist and only continues
/// with a strong password; step 2 calls [onSubmit] only when both match.
class PasswordForm extends StatefulWidget {
  const PasswordForm({super.key, required this.submitLabel, required this.onSubmit, this.busy = false});

  final String submitLabel;
  final void Function(String password) onSubmit;
  final bool busy;

  @override
  State<PasswordForm> createState() => _PasswordFormState();
}

class _PasswordFormState extends State<PasswordForm> {
  final _pw = TextEditingController();
  final _confirm = TextEditingController();
  final _pwFocus = FocusNode();
  final _confirmFocus = FocusNode();
  bool _confirming = false;
  bool _obscure = true;
  String? _pwError;
  String? _confirmError;

  static final _ok = AppFont.style(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.primary);
  static final _todo = AppFont.style(fontSize: 12, color: AppColors.textSecondary);
  static final _back = AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary);

  @override
  void initState() {
    super.initState();
    // Rebuild on every keystroke so the checklist ticks live; it is a handful of small widgets.
    _pw.addListener(() => setState(() => _pwError = null));
    _confirm.addListener(() {
      if (_confirmError != null) setState(() => _confirmError = null);
    });
  }

  @override
  void dispose() {
    _pw.dispose();
    _confirm.dispose();
    _pwFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  void _next() {
    if (!isStrongPassword(_pw.text)) return setState(() => _pwError = 'Password does not meet all the rules below');
    setState(() => _confirming = true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _confirmFocus.requestFocus());
  }

  void _submit() {
    if (_confirm.text != _pw.text) return setState(() => _confirmError = 'Passwords do not match');
    if (!widget.busy) widget.onSubmit(_pw.text);
  }

  void _edit() => setState(() {
        _confirming = false;
        _confirm.clear();
        _confirmError = null;
      });

  Widget get _eye => GestureDetector(
        onTap: () => setState(() => _obscure = !_obscure),
        behavior: HitTestBehavior.opaque,
        child: Icon(eyeIcon(_obscure), size: 20, color: AppColors.textSecondary),
      );

  Widget _passwordStep() => Column(
        key: const ValueKey('pw'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PillField(
            controller: _pw,
            focusNode: _pwFocus,
            icon: LucideIcons.lock,
            hint: 'New password',
            errorText: _pwError,
            obscureText: _obscure,
            suffixIcon: _eye,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.newPassword],
            onSubmitted: (_) => _next(),
          ),
          const SizedBox(height: 12),
          for (final rule in passwordRules)
            Padding(
              padding: const EdgeInsets.only(left: 20, bottom: 4),
              child: Row(
                children: [
                  Icon(rule.test(_pw.text) ? LucideIcons.circleCheck : LucideIcons.circle, size: 14,
                      color: rule.test(_pw.text) ? AppColors.primary : AppColors.textSecondary),
                  const SizedBox(width: 8),
                  Text(rule.label, style: rule.test(_pw.text) ? _ok : _todo),
                ],
              ),
            ),
          const SizedBox(height: 28),
          PrimaryPillButton(label: 'Continue', onPressed: _next),
        ],
      );

  Widget _confirmStep() => Column(
        key: const ValueKey('confirm'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PillField(
            controller: _confirm,
            focusNode: _confirmFocus,
            icon: LucideIcons.lockKeyhole,
            hint: 'Confirm password',
            errorText: _confirmError,
            obscureText: _obscure,
            suffixIcon: _eye,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.newPassword],
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 28),
          PrimaryPillButton(label: widget.submitLabel, loading: widget.busy, onPressed: _submit),
          const SizedBox(height: 8),
          Center(
            child: TextButton(onPressed: widget.busy ? null : _edit, child: Text('Change password', style: _back)),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        child: _confirming ? _confirmStep() : _passwordStep(),
      );
}
