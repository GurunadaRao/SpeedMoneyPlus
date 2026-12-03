import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text_theme.dart';

/// Root messenger so toasts work from any screen (and after navigation), without a BuildContext.
final GlobalKey<ScaffoldMessengerState> rootMessengerKey = GlobalKey<ScaffoldMessengerState>();

abstract final class AppToast {
  static void success(String message) => _show(message, AppColors.primary, Icons.check_circle_outline);
  static void error(String message) => _show(message, AppColors.error, Icons.error_outline);
  static void info(String message) => _show(message, AppColors.primaryDark, Icons.info_outline);

  static void _show(String message, Color color, IconData icon) {
    final messenger = rootMessengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: color,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppColors.radiusXS)),
          content: Row(
            children: [
              Icon(icon, color: Colors.white, size: 20),
              const SizedBox(width: 12),
              Expanded(child: Text(message, style: AppFont.style(fontSize: 14, fontWeight: FontWeight.w500, color: Colors.white))),
            ],
          ),
        ),
      );
  }
}
