import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_tokens.dart';
import '../../../../core/ui/index.dart';
import '../../../ops_common/ops_common.dart';
import '../../domain/audit_models.dart';
import '../audit_providers.dart';

/// Who did what and when. Filter by event type or by actor (not both), and by date range.
class AuditScreen extends ConsumerStatefulWidget {
  const AuditScreen({super.key});

  @override
  ConsumerState<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends ConsumerState<AuditScreen> {
  final _text = TextEditingController();
  bool _byActor = false;

  AuditFilter get _filter => ref.read(auditFilterProvider);

  void _apply({String? from, String? to, bool keepDates = true}) {
    final t = _text.text.trim();
    final f = _filter;
    ref.read(auditFilterProvider.notifier).set(AuditFilter(
          type: !_byActor && t.isNotEmpty ? t : null,
          uid: _byActor && t.isNotEmpty ? t : null,
          from: from ?? (keepDates ? f.from : null),
          to: to ?? (keepDates ? f.to : null),
        ));
  }

  Future<void> _date(bool isFrom) async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: now, firstDate: DateTime(2024), lastDate: now);
    if (d != null) _apply(from: isFrom ? ymd(d) : null, to: isFrom ? null : ymd(d));
  }

  Future<void> _export() async {
    try {
      final csv = await ref.read(auditRepositoryProvider).csv(_filter);
      if (mounted) await showCsvDialog(context, 'Audit trail (CSV)', csv);
    } catch (e) {
      if (mounted) opsToast(context, opsError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = ref.watch(auditFilterProvider);
    final feed = ref.watch(auditFeedProvider);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Wrap(spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(
            width: 240,
            child: AppTextField(
              label: _byActor ? 'Actor id' : 'Event type, e.g. loan_approved',
              controller: _text,
              onFieldSubmitted: (_) => _apply(),
            ),
          ),
          SegmentedButton<bool>(
            segments: const [ButtonSegment(value: false, label: Text('Type')), ButtonSegment(value: true, label: Text('Actor'))],
            selected: {_byActor},
            onSelectionChanged: (s) => setState(() => _byActor = s.first),
          ),
          AppButton(label: f.from == null ? 'From' : 'From ${f.from}', variant: AppButtonVariant.secondary, onPressed: () => _date(true)),
          AppButton(label: f.to == null ? 'To' : 'To ${f.to}', variant: AppButtonVariant.secondary, onPressed: () => _date(false)),
          AppButton(label: 'Search', onPressed: _apply),
          AppButton(
            label: 'Clear',
            variant: AppButtonVariant.ghost,
            onPressed: () {
              _text.clear();
              ref.read(auditFilterProvider.notifier).set(const AuditFilter());
            },
          ),
          AppButton(label: 'Export CSV', icon: Icons.download, variant: AppButtonVariant.secondary, onPressed: _export),
        ]),
      ),
      Expanded(
        child: OpsBody<AuditFeed>(
          value: feed,
          onRetry: () => ref.invalidate(auditFeedProvider),
          data: (d) => d.events.isEmpty
              ? const Center(
                  child: SingleChildScrollView(
                    child: AppEmptyState(icon: LucideIcons.history, title: 'No events match.', description: 'Try a different type, actor or date range.'),
                  ),
                )
              : ListView(padding: const EdgeInsets.fromLTRB(AppSpacing.md, 0, AppSpacing.md, AppSpacing.lg), children: [
                  for (final e in d.events) _EventTile(e),
                  if (d.nextCursor != null)
                    Padding(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      child: Center(
                        child: AppButton(label: 'Load more', variant: AppButtonVariant.secondary, onPressed: () => ref.read(auditFeedProvider.notifier).loadMore()),
                      ),
                    ),
                ]),
        ),
      ),
    ]);
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile(this.e);
  final AuditEvent e;

  @override
  Widget build(BuildContext context) {
    final meta = e.meta.entries.map((m) => '${m.key}: ${m.value}').join(' · ');
    final theme = Theme.of(context);
    return AppCard(
      margin: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(e.type, style: theme.textTheme.titleSmall),
        const SizedBox(height: AppSpacing.xxs),
        Text([stamp(e.at), if (e.uid != null) 'by ${e.uid}', if (meta.isNotEmpty) meta].join('\n'),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ]),
    );
  }
}
