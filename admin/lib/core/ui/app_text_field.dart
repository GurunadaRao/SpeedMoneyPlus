import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_tokens.dart';
import 'app_dialogs.dart';

/// Material 3 outlined text field with a persistent floating label (never hint-only), helper and error text.
/// Look comes from `inputDecorationTheme`; this adds the project defaults and the common variants.
class AppTextField extends StatefulWidget {
  final String label;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String? initialValue;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;
  final TextCapitalization textCapitalization;
  final String? Function(String?)? validator;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onFieldSubmitted;
  final VoidCallback? onTap;
  final String? helperText;
  final String? errorText;
  final String? prefixText;
  final IconData? prefixIcon;
  final Widget? suffix;
  final int? maxLength;
  final int? maxLines;
  final int? minLines;
  final bool enabled;
  final bool readOnly;
  final bool autofocus;
  final bool obscureText;

  /// Shows a 48 dp show/hide button (password fields).
  final bool passwordToggle;

  const AppTextField({
    super.key,
    required this.label,
    this.controller,
    this.focusNode,
    this.initialValue,
    this.keyboardType,
    this.textInputAction,
    this.autofillHints,
    this.inputFormatters,
    this.textCapitalization = TextCapitalization.none,
    this.validator,
    this.onChanged,
    this.onFieldSubmitted,
    this.onTap,
    this.helperText,
    this.errorText,
    this.prefixText,
    this.prefixIcon,
    this.suffix,
    this.maxLength,
    this.maxLines = 1,
    this.minLines,
    this.enabled = true,
    this.readOnly = false,
    this.autofocus = false,
    this.obscureText = false,
    this.passwordToggle = false,
  });

  /// Password field with a show/hide toggle.
  const AppTextField.password({
    super.key,
    this.label = 'Password',
    this.controller,
    this.focusNode,
    this.textInputAction,
    this.autofillHints,
    this.validator,
    this.onChanged,
    this.onFieldSubmitted,
    this.helperText,
    this.errorText,
    this.enabled = true,
  })  : initialValue = null,
        keyboardType = TextInputType.visiblePassword,
        inputFormatters = null,
        textCapitalization = TextCapitalization.none,
        onTap = null,
        prefixText = null,
        prefixIcon = null,
        suffix = null,
        maxLength = null,
        maxLines = 1,
        minLines = null,
        readOnly = false,
        autofocus = false,
        obscureText = true,
        passwordToggle = true;

  /// Indian mobile number: digits only, 10 long, "+91" prefix.
  AppTextField.phone({
    super.key,
    this.label = 'Mobile number',
    this.controller,
    this.focusNode,
    this.textInputAction,
    this.validator,
    this.onChanged,
    this.onFieldSubmitted,
    this.helperText,
    this.errorText,
    this.enabled = true,
  })  : initialValue = null,
        keyboardType = TextInputType.phone,
        autofillHints = const [AutofillHints.telephoneNumberNational],
        inputFormatters = [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
        textCapitalization = TextCapitalization.none,
        onTap = null,
        prefixText = '+91 ',
        prefixIcon = null,
        suffix = null,
        maxLength = null,
        maxLines = 1,
        minLines = null,
        readOnly = false,
        autofocus = false,
        obscureText = false,
        passwordToggle = false;

  @override
  State<AppTextField> createState() => _AppTextFieldState();
}

class _AppTextFieldState extends State<AppTextField> {
  late bool _obscure = widget.obscureText;

  @override
  Widget build(BuildContext context) {
    final decoration = InputDecoration(
      labelText: widget.label,
      helperText: widget.helperText,
      errorText: widget.errorText,
      prefixText: widget.prefixText,
      prefixIcon: widget.prefixIcon == null ? null : Icon(widget.prefixIcon, size: AppIconSize.md),
      suffixIcon: widget.passwordToggle
          ? IconButton(
              tooltip: _obscure ? 'Show password' : 'Hide password',
              icon: Icon(_obscure ? LucideIcons.eye : LucideIcons.eyeOff),
              onPressed: () => setState(() => _obscure = !_obscure),
            )
          : widget.suffix,
      counterText: '',
    );

    return TextFormField(
      controller: widget.controller,
      focusNode: widget.focusNode,
      initialValue: widget.controller == null ? widget.initialValue : null,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      autofillHints: widget.autofillHints,
      inputFormatters: widget.inputFormatters,
      textCapitalization: widget.textCapitalization,
      validator: widget.validator,
      onChanged: widget.onChanged,
      onFieldSubmitted: widget.onFieldSubmitted,
      onTap: widget.onTap,
      maxLength: widget.maxLength,
      maxLines: _obscure ? 1 : widget.maxLines,
      minLines: widget.minLines,
      enabled: widget.enabled,
      readOnly: widget.readOnly,
      autofocus: widget.autofocus,
      obscureText: _obscure,
      decoration: decoration,
    );
  }
}

class AppSelectOption<T> {
  final T value;
  final String label;
  const AppSelectOption(this.value, this.label);
}

/// A field that opens a bottom sheet list (long lists such as states or banks; the current choice is checked).
/// For two to four exclusive options use `SegmentedButton`; for a short fixed list use `DropdownMenu`.
class AppSelectField<T> extends StatelessWidget {
  final String label;
  final T? value;
  final List<AppSelectOption<T>> options;
  final ValueChanged<T> onChanged;
  final String? errorText;
  final String? helperText;
  final String? sheetTitle;
  final bool enabled;

  const AppSelectField({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.errorText,
    this.helperText,
    this.sheetTitle,
    this.enabled = true,
  });

  String? get _selectedLabel {
    for (final o in options) {
      if (o.value == value) return o.label;
    }
    return null;
  }

  Future<void> _open(BuildContext context) async {
    final picked = await showAppSheet<T>(
      context,
      title: sheetTitle ?? label,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          for (final o in options)
            ListTile(
              title: Text(o.label),
              selected: o.value == value,
              trailing: o.value == value ? const Icon(LucideIcons.check) : null,
              onTap: () => Navigator.of(ctx).pop(o.value),
            ),
          const SizedBox(height: AppSpacing.md),
        ],
      ),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedLabel;
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      value: selected ?? 'Not selected',
      excludeSemantics: true,
      onTap: enabled ? () => _open(context) : null,
      child: InkWell(
        borderRadius: AppRadius.fieldAll,
        onTap: enabled ? () => _open(context) : null,
        child: InputDecorator(
          isEmpty: selected == null,
          decoration: InputDecoration(
            labelText: label,
            helperText: helperText,
            errorText: errorText,
            enabled: enabled,
            suffixIcon: const Icon(LucideIcons.chevronDown),
          ),
          child: Text(
            selected ?? '',
            style: theme.textTheme.bodyLarge,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}
