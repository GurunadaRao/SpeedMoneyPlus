import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text_theme.dart';

/// Pill-styled dropdown matching [PillField] (gender / state pickers).
class PillDropdown<T> extends StatelessWidget {
  const PillDropdown({
    super.key,
    required this.value,
    required this.hint,
    required this.icon,
    required this.items,
    required this.onChanged,
    this.errorText,
  });

  final T? value;
  final String hint;
  final IconData icon;
  final Map<T, String> items;
  final ValueChanged<T?> onChanged;
  final String? errorText;

  OutlineInputBorder _border(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppColors.radiusPill),
        borderSide: BorderSide(color: c, width: w),
      );

  @override
  Widget build(BuildContext context) {
    final hasError = errorText != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<T>(
          initialValue: value,
          isExpanded: true,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.textSecondary),
          style: AppFont.style(fontSize: 15, fontWeight: FontWeight.w500),
          borderRadius: BorderRadius.circular(AppColors.radiusXS),
          decoration: InputDecoration(
            prefixIcon: Icon(icon, size: 20, color: AppColors.textSecondary),
            hintText: hint,
            hintStyle: AppFont.style(fontSize: 15, color: AppColors.textSecondary.withValues(alpha: 0.6)),
            filled: true,
            fillColor: AppColors.surface,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            border: _border(AppColors.border),
            enabledBorder: _border(hasError ? AppColors.error : AppColors.border),
            focusedBorder: _border(hasError ? AppColors.error : AppColors.primary, 1.5),
          ),
          items: [for (final e in items.entries) DropdownMenuItem<T>(value: e.key, child: Text(e.value))],
          onChanged: onChanged,
        ),
        if (hasError)
          Padding(
            padding: const EdgeInsets.only(left: 20, top: 8),
            child: Text(errorText!, style: AppFont.style(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.error)),
          ),
      ],
    );
  }
}
