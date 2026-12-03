import 'package:admin/core/theme/app_theme.dart';
import 'package:admin/core/ui/index.dart';
import 'package:admin/core/widgets/async_view.dart';
import 'package:admin/core/widgets/status_pill.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/viewport.dart';

const _long = 'Venkata Subramanian Ramakrishnan with a very long status label that must wrap or clip';

Future<void> _pump(WidgetTester t, Widget body) async {
  applyViewport(t, const Size(400, 800));
  await t.pumpWidget(const SizedBox());
  await t.pumpWidget(MaterialApp(theme: AppTheme.light(), home: Scaffold(body: body)));
  await t.pumpAndSettle();
}

void main() {
  overflowSweep('shared kit: panel, stat tiles, badges, buttons, states', (t) async {
    await _pump(
      t,
      ListView(padding: const EdgeInsets.all(16), children: [
        const AppPanel(title: _long, icon: Icons.info, trailing: AppBadge(label: _long), child: AppDetailRow(label: 'Label', value: _long)),
        const AppStatTile(label: _long, value: '₹12,34,56,789.00', caption: _long),
        AppTileGrid(children: const [
          AppStatTile(label: 'Loans', value: '12'),
          AppStatTile(label: 'Outstanding', value: '₹12,34,56,789'),
        ]),
        const StatusPill(_long),
        const Wrap(spacing: 8, children: [
          AppBadge(label: 'Approved', tone: AppBadgeTone.success),
          AppBadge(label: 'Pending review', tone: AppBadgeTone.warning),
          AppBadge(label: 'Rejected', tone: AppBadgeTone.danger),
        ]),
        AppButton(label: _long, expanded: true, onPressed: () {}),
        AppButton(label: 'Reject', variant: AppButtonVariant.dangerOutlined, onPressed: () {}),
        const AppAlert(title: _long, tone: AppAlertTone.danger),
        const AppEmptyState(icon: Icons.inbox, title: _long, description: _long),
      ]),
    );
  });

  testWidgets('AsyncView error shows the message and a Retry that retries', (t) async {
    var retries = 0;
    await _pump(
      t,
      AsyncView<int>(value: AsyncValue.error(Exception('x'), StackTrace.empty), onRetry: () => retries++, data: (_) => const SizedBox()),
    );
    expect(find.text('Retry'), findsOneWidget);
    expect(t.getSize(find.widgetWithText(FilledButton, 'Retry')).height, greaterThanOrEqualTo(44));
    await t.tap(find.text('Retry'));
    expect(retries, 1);
  });

  testWidgets('kit tap targets are at least 44 dp', (t) async {
    await _pump(t, Column(children: [
      AppButton(label: 'Small', size: AppButtonSize.sm, onPressed: () {}),
      AppButton(label: 'Medium', onPressed: () {}),
    ]));
    for (final label in ['Small', 'Medium']) {
      expect(t.getSize(find.widgetWithText(FilledButton, label)).height, greaterThanOrEqualTo(44));
    }
  });
}
