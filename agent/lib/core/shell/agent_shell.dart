import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/field/presentation/field_providers.dart';
import '../router/app_router.dart';
import '../theme/app_colors.dart';
import '../ui/agent_ui.dart';

/// The pages reachable from the drawer, in menu order.
const agentDestinations = <({String route, String label, IconData icon})>[
  (route: AppRoutes.dashboard, label: 'Dashboard', icon: Icons.dashboard_outlined),
  (route: AppRoutes.collectQueue, label: 'Collect', icon: Icons.currency_rupee),
  (route: AppRoutes.customers, label: 'Customers', icon: Icons.groups_outlined),
  (route: AppRoutes.followUps, label: 'Follow-ups', icon: Icons.event_note_outlined),
  (route: AppRoutes.collections, label: 'Cash in hand', icon: Icons.account_balance_wallet_outlined),
  (route: AppRoutes.performance, label: 'Performance', icon: Icons.flag_outlined),
  (route: AppRoutes.profile, label: 'Profile', icon: Icons.badge_outlined),
];

/// App bar (page title) and the navigation drawer around every top-level page.
class AgentShell extends ConsumerWidget {
  const AgentShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final index = agentDestinations.indexWhere((d) => d.route == location);
    final String title;
    if (location == AppRoutes.dashboard) {
      final name = ref.watch(agentProfileProvider).asData?.value.name.trim() ?? '';
      title = name.isEmpty ? 'Dashboard' : 'Hello, ${name.split(' ').first}';
    } else {
      title = index < 0 ? 'SpeedMoney Agent' : agentDestinations[index].label;
    }
    return Scaffold(
      appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      drawer: _AgentDrawer(selected: index),
      body: child,
    );
  }
}

class _AgentDrawer extends ConsumerWidget {
  const _AgentDrawer({required this.selected});
  final int selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final me = ref.watch(agentProfileProvider).asData?.value;
    return NavigationDrawer(
      selectedIndex: selected < 0 ? null : selected,
      onDestinationSelected: (i) {
        Scaffold.of(context).closeDrawer();
        context.go(agentDestinations[i].route);
      },
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 16, 16, 16),
          child: Row(children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: AppColors.primaryContainer,
              child: Text(initialOf(me?.name ?? ''), style: t.titleMedium?.copyWith(color: AppColors.primaryDark)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(me?.name ?? 'Field agent', style: t.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                if (me?.email != null) Text(me!.email!, style: t.bodySmall?.copyWith(color: AppColors.textMuted), maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
          ]),
        ),
        const Divider(indent: 28, endIndent: 28),
        const SizedBox(height: 8),
        for (final d in agentDestinations) NavigationDrawerDestination(icon: Icon(d.icon), label: Text(d.label)),
      ],
    );
  }
}
