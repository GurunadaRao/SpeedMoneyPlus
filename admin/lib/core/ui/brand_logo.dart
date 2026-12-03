import 'package:material_ui/material_ui.dart';
import '../theme/app_text_theme.dart';
import '../theme/app_colors.dart';

class BrandLogo extends StatelessWidget {
  final double size;
  final bool showWordmark;
  final bool isDark;
  final VoidCallback? onTap;

  const BrandLogo({
    super.key,
    this.size = 44,
    this.showWordmark = true,
    this.isDark = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final safeShowWordmark =
        showWordmark && MediaQuery.sizeOf(context).width > 360;

    Widget logoWidget = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Brand Emblem Image Asset
        Semantics(
          label: 'SpeedMoney logo',
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: isDark ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(size * 0.22),
            ),
            padding: EdgeInsets.all(isDark ? size * 0.08 : 0),
            child: Image.asset(
              'assets/images/LOGO.png',
              fit: BoxFit.contain,
              errorBuilder:
                  (context, error, stackTrace) => Image.asset(
                    'assets/images/admin_logo.png',
                    fit: BoxFit.contain,
                    errorBuilder:
                        (context, error, stackTrace) => SizedBox(
                          width: size,
                          height: size,
                          child: CustomPaint(painter: _BrandLogoPainter()),
                        ),
                  ),
            ),
          ),
        ),
        if (safeShowWordmark) ...[
          const SizedBox(width: 12),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'SPEED',
                      maxLines: 1,
                      style: AppFont.style(
                        fontSize: size * 0.46,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 2.2,
                        color: isDark ? Colors.white : AppColors.primary,
                        height: 1.0,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 12,
                        height: 1,
                        color:
                            isDark ? AppColors.accentLight : AppColors.accent,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'MONEY',
                            maxLines: 1,
                            style: AppFont.style(
                              fontSize: size * 0.20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.8,
                              color:
                                  isDark
                                      ? Colors.white70
                                      : AppColors.primaryDark,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Container(
                        width: 12,
                        height: 1,
                        color:
                            isDark ? AppColors.accentLight : AppColors.accent,
                      ),
                    ],
                  ),
                  const SizedBox(height: 1),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'ADMIN PORTAL',
                      maxLines: 1,
                      style: AppFont.style(
                        fontSize: size * 0.16,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        color:
                            isDark ? AppColors.accentLight : AppColors.secondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );

    if (onTap != null) {
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(onTap: onTap, child: logoWidget),
      );
    }

    return logoWidget;
  }
}

class _BrandLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    // Navy & Green Outer Circular Arc
    final navyPaint =
        Paint()
          ..color = AppColors.primary
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * 0.08
          ..strokeCap = StrokeCap.round;

    final greenPaint =
        Paint()
          ..color = AppColors.secondary
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * 0.08
          ..strokeCap = StrokeCap.round;

    final goldPaint =
        Paint()
          ..color = AppColors.accent
          ..style = PaintingStyle.fill;

    // Draw circular ring arcs
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 0.85),
      -2.4,
      3.2,
      false,
      navyPaint,
    );

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius * 0.85),
      1.1,
      2.5,
      false,
      greenPaint,
    );

    // Growth Bars in Gold (Bottom left inside circle)
    final barWidth = size.width * 0.05;
    final barBaseY = center.dy + radius * 0.45;

    // Bar 1
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          center.dx - radius * 0.45,
          barBaseY - radius * 0.20,
          barWidth,
          radius * 0.20,
        ),
        const Radius.circular(2),
      ),
      goldPaint,
    );
    // Bar 2
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          center.dx - radius * 0.35,
          barBaseY - radius * 0.35,
          barWidth,
          radius * 0.35,
        ),
        const Radius.circular(2),
      ),
      goldPaint,
    );
    // Bar 3
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          center.dx - radius * 0.25,
          barBaseY - radius * 0.50,
          barWidth,
          radius * 0.50,
        ),
        const Radius.circular(2),
      ),
      goldPaint,
    );

    // Stylized "V" in Navy & Green
    final vPath = Path();
    vPath.moveTo(center.dx - radius * 0.45, center.dy - radius * 0.40);
    vPath.lineTo(center.dx - radius * 0.05, center.dy + radius * 0.48);
    vPath.lineTo(center.dx + radius * 0.48, center.dy - radius * 0.45);

    final vStroke =
        Paint()
          ..color = AppColors.primary
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * 0.12
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(vPath, vStroke);

    // Human/Growth Dot in Green
    final greenDotPaint =
        Paint()
          ..color = AppColors.secondary
          ..style = PaintingStyle.fill;

    canvas.drawCircle(
      Offset(center.dx + radius * 0.15, center.dy - radius * 0.38),
      radius * 0.14,
      greenDotPaint,
    );

    // Leaf accent at top right
    final leafPaint =
        Paint()
          ..color = const Color(0xFF4CAF50)
          ..style = PaintingStyle.fill;

    final leafPath = Path();
    leafPath.moveTo(center.dx + radius * 0.52, center.dy - radius * 0.55);
    leafPath.quadraticBezierTo(
      center.dx + radius * 0.70,
      center.dy - radius * 0.70,
      center.dx + radius * 0.72,
      center.dy - radius * 0.45,
    );
    leafPath.quadraticBezierTo(
      center.dx + radius * 0.55,
      center.dy - radius * 0.38,
      center.dx + radius * 0.52,
      center.dy - radius * 0.55,
    );
    canvas.drawPath(leafPath, leafPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
