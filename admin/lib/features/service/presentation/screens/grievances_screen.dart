import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/auth/admin_permissions.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../core/widgets/async_view.dart';
import '../../../../core/widgets/permission_gate.dart';
import '../../../../core/widgets/status_pill.dart';
import '../../domain/service_models.dart';
import '../service_providers.dart';

final _day = DateFormat('d MMM y');

PillTone grievanceTone(GrievanceStatus s) => switch (s) {
      GrievanceStatus.open => PillTone.warn,
      GrievanceStatus.inProgress => PillTone.info,
      GrievanceStatus.escalated => PillTone.bad,
      GrievanceStatus.resolved => PillTone.good,
      GrievanceStatus.closed => PillTone.neutral,
    };

/// Customer complaints, newest first, filterable by status. Overdue ones (past the resolution deadline) are flagged.
class GrievancesScreen extends ConsumerStatefulWidget {
  const GrievancesScreen({super.key});

  @override
  ConsumerState<GrievancesScreen> createState() => _GrievancesScreenState();
}

class _GrievancesScreenState extends ConsumerState<GrievancesScreen> {
  GrievanceStatus? _filter;

  Widget _chip(String label, GrievanceStatus? value) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(label: Text(label), selected: _filter == value, onSelected: (_) => setState(() => _filter = value)),
      );

  @override
  Widget build(BuildContext context) {
    final provider = grievancesProvider(_filter);
    return PermissionGate(
      permission: AdminPermission.grievancesManage,
      child: Column(children: [
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            children: [_chip('All', null), for (final s in GrievanceStatus.values) _chip(s.label, s)],
          ),
        ),
        Expanded(
          child: AsyncView<List<Grievance>>(
            value: ref.watch(provider),
            onRetry: () => ref.invalidate(provider),
            data: (list) => RefreshableList(
              onRefresh: () async {
                ref.invalidate(provider);
                await ref.read(provider.future);
              },
              emptyText: 'No complaints here.',
              children: [for (final g in list) _GrievanceTile(g)],
            ),
          ),
        ),
      ]),
    );
  }
}

class _GrievanceTile extends StatelessWidget {
  const _GrievanceTile(this.g);
  final Grievance g;

  @override
  Widget build(BuildContext context) {
    final overdue = g.isOverdue(DateTime.now());
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        onTap: () => context.go(AppRoutes.grievance(g.id)),
        title: Text(g.subject, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('${g.categoryLabel} · ${g.createdAt == null ? '' : _day.format(g.createdAt!)}${g.assignedTo == null ? ' · Unassigned' : ''}'),
        ),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          StatusPill(g.status.label, tone: grievanceTone(g.status)),
          if (overdue) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Overdue', style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.error))),
        ]),
      ),
    );
  }
}
