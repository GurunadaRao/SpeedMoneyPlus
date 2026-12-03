import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text_theme.dart';

/// The rounded 30px input used across auth and onboarding (source: `_SmartField` / `_buildPillField`).
/// Only repaints its own border/icon on focus; [errorText] is shown under the field.
class PillField extends StatelessWidget {
  const PillField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.icon,
    required this.hint,
    this.errorText,
    this.keyboardType,
    this.textInputAction,
    this.textCapitalization = TextCapitalization.none,
    this.inputFormatters,
    this.maxLength,
    this.prefixText,
    this.readOnly = false,
    this.onTap,
    this.onSubmitted,
    this.suffixIcon,
    this.autofillHints,
    this.obscureText = false,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final IconData icon;
  final String hint;
  final String? errorText;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final TextCapitalization textCapitalization;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  final String? prefixText;
  final bool readOnly;
  final VoidCallback? onTap;
  final ValueChanged<String>? onSubmitted;
  final Widget? suffixIcon;
  final List<String>? autofillHints;

  /// Password fields: hides the text and turns off suggestions/autocorrect.
  final bool obscureText;

  static final _body = AppFont.style(fontSize: 15, fontWeight: FontWeight.w500);
  static final _hint = AppFont.style(fontSize: 15, color: AppColors.textSecondary.withValues(alpha: 0.6));
  static final _prefix = AppFont.style(fontSize: 15, fontWeight: FontWeight.w600);
  static final _error = AppFont.style(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.error);

  OutlineInputBorder _border(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppColors.radiusPill),
        borderSide: BorderSide(color: color, width: width),
      );

  @override
  Widget build(BuildContext context) {
    final hasError = errorText != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListenableBuilder(
          listenable: focusNode,
          builder: (_, _) {
            final iconColor = focusNode.hasFocus ? AppColors.primary : AppColors.textSecondary;
            final leading = Icon(icon, size: 20, color: iconColor);
            return TextFormField(
              controller: controller,
              focusNode: focusNode,
              keyboardType: keyboardType,
              textInputAction: textInputAction,
              textCapitalization: textCapitalization,
              inputFormatters: inputFormatters,
              maxLength: maxLength,
              readOnly: readOnly,
              onTap: onTap,
              autofillHints: autofillHints,
              obscureText: obscureText,
              enableSuggestions: !obscureText,
              autocorrect: !obscureText,
              onFieldSubmitted: onSubmitted,
              style: _body,
              decoration: InputDecoration(
                prefixIcon: prefixText == null
                    ? leading
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(padding: const EdgeInsets.only(left: 18, right: 8), child: leading),
                          Text(prefixText!, style: _prefix),
                          const SizedBox(width: 2),
                        ],
                      ),
                prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 24),
                suffixIcon: suffixIcon == null ? null : Padding(padding: const EdgeInsets.only(right: 16), child: suffixIcon),
                suffixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 24),
                filled: true,
                fillColor: AppColors.surface,
                hintText: hint,
                hintStyle: _hint,
                counterText: '',
                contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                border: _border(AppColors.border),
                enabledBorder: _border(hasError ? AppColors.error : AppColors.border),
                focusedBorder: _border(hasError ? AppColors.error : AppColors.primary, 1.5),
              ),
            );
          },
        ),
        if (hasError)
          Padding(
            padding: const EdgeInsets.only(left: 20, top: 8),
            child: Text(errorText!, style: _error),
          ),
      ],
    );
  }
}

/// Eye icon for the show/hide toggle on password fields.
IconData eyeIcon(bool obscured) => obscured ? LucideIcons.eyeOff : LucideIcons.eye;
