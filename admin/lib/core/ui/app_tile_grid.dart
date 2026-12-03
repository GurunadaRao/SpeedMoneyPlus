import 'package:material_ui/material_ui.dart';

import '../theme/app_tokens.dart';

/// Equal-width columns whose rows take the height of their tallest tile, so tiles grow with large text instead of
/// overflowing (a fixed `childAspectRatio` does not). Columns drop to [compactColumns] below [breakpoint].
class AppTileGrid extends StatelessWidget {
  const AppTileGrid({
    super.key,
    required this.children,
    this.columns = 4,
    this.compactColumns = 2,
    this.breakpoint = 600,
    this.gap = AppSpacing.sm,
  });

  final List<Widget> children;
  final int columns;
  final int compactColumns;
  final double breakpoint;
  final double gap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, c) {
          final n = (c.maxWidth < breakpoint ? compactColumns : columns).clamp(1, 12);
          final rows = <Widget>[];
          for (var i = 0; i < children.length; i += n) {
            final slice = children.skip(i).take(n).toList();
            rows.add(IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var j = 0; j < n; j++) ...[
                  if (j > 0) SizedBox(width: gap),
                  Expanded(child: j < slice.length ? slice[j] : const SizedBox.shrink()),
                ],
              ]),
            ));
          }
          return Column(children: [
            for (var i = 0; i < rows.length; i++) ...[if (i > 0) SizedBox(height: gap), rows[i]],
          ]);
        },
      );
}
