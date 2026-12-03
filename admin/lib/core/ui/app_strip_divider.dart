import 'package:material_ui/material_ui.dart';
import '../theme/app_colors.dart';

class AppStripDivider extends StatelessWidget {
  final double height;
  final Color? color;

  const AppStripDivider({
    super.key,
    this.height = 4.0,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      width: double.infinity,
      color: color ?? AppColors.blackStrips,
    );
  }
}
