import 'package:material_ui/material_ui.dart';

import '../ui/app_badge.dart';

enum PillTone { good, warn, bad, info, neutral }

/// A small coloured label. Colour is never the only signal: the text always says the status.
/// Renders the shared [AppBadge] so every status chip in the console looks the same.
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, this.tone = PillTone.neutral});

  final String label;
  final PillTone tone;

  @override
  Widget build(BuildContext context) => AppBadge(
        label: label,
        tone: switch (tone) {
          PillTone.good => AppBadgeTone.success,
          PillTone.warn => AppBadgeTone.warning,
          PillTone.bad => AppBadgeTone.danger,
          PillTone.info => AppBadgeTone.info,
          PillTone.neutral => AppBadgeTone.neutral,
        },
      );
}
