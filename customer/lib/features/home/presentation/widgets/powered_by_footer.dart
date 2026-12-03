import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';

/// Brand "POWERED BY" footer tag pinned to the bottom of the home screen.
class PoweredByFooter extends StatelessWidget {
  const PoweredByFooter({super.key});

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(
        top: 24,
        bottom: bottomInset > 0 ? bottomInset + 20 : 34,
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'POWERED BY',
              style: AppFont.style(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 2.2,
                color: const Color(0xFF94A3B8),
              ),
            ),
            const SizedBox(height: 5),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'SpeedMoney',
                    style: AppFont.style(
                      fontSize: 18.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: AppColors.primary,
                    ),
                  ),
                  TextSpan(
                    text: ' Plus',
                    style: AppFont.style(
                      fontSize: 18.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
