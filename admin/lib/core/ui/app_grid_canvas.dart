import 'package:material_ui/material_ui.dart';

class AppGridCanvas extends StatelessWidget {
  final Widget child;
  final double gridSpacing;

  const AppGridCanvas({
    super.key,
    required this.child,
    this.gridSpacing = 20.0,
  });

  @override
  Widget build(BuildContext context) {
    return child;
  }
}

