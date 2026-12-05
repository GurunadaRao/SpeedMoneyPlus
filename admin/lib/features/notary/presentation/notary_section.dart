import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/ui/index.dart';
import '../../../core/widgets/async_view.dart' show errorText;
import '../../loans/presentation/widgets/loan_dialogs.dart' show showReasonDialog;
import '../../loans/presentation/widgets/loan_document_panels.dart' show showImageViewer;
import '../data/notary_repository.dart';
import '../domain/notary_models.dart';
import 'notary_upload_dialog.dart';

final _date = DateFormat('d MMM yyyy');

/// Notary documents stored under one customer. Only mount this for admins holding `notary.manage`.
class NotarySection extends ConsumerStatefulWidget {
  const NotarySection({super.key, required this.uid});
  final String uid;

  @override
  ConsumerState<NotarySection> createState() => _NotarySectionState();
}

class _NotarySectionState extends ConsumerState<NotarySection> {
  bool _busy = false;

  void _refresh() => ref.invalidate(notaryDocumentsProvider(widget.uid));

  Future<void> _upload() async {
    if (await showNotaryUploadDialog(context, widget.uid) && mounted) {
      _refresh();
      AppToast.success(context, 'Uploaded');
    }
  }

  Future<void> _view(NotaryDocument d) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final uri = await ref.read(notaryRepositoryProvider).viewUrl(d.docId);
      if (!mounted) return;
      if (d.mime.startsWith('image/')) {
        await showImageViewer(context, title: d.title, url: uri); // pictures open inside the app (pinch to zoom)
      } else if (!await ref.read(externalLinkLauncherProvider)(uri) && mounted) {
        AppToast.error(context, 'Could not open the document.'); // PDFs go to the phone's PDF viewer
      }
    } catch (e) {
      if (mounted) AppToast.error(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(NotaryDocument d) async {
    if (_busy) return;
    final reason = await showReasonDialog(context, title: 'Remove this document?', label: 'Reason (kept in the audit trail)', confirmLabel: 'Remove', destructive: true);
    if (reason == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(notaryRepositoryProvider).remove(d.docId, reason: reason);
      _refresh();
      if (mounted) AppToast.success(context, 'Document removed');
    } catch (e) {
      if (mounted) AppToast.error(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final docs = ref.watch(notaryDocumentsProvider(widget.uid));
    return AppPanel(
      title: 'Notary documents',
      margin: EdgeInsets.zero,
      trailing: Align(
        alignment: Alignment.centerRight,
        child: AppButton(size: AppButtonSize.sm, icon: LucideIcons.upload, label: 'Upload', onPressed: _busy ? null : _upload),
      ),
      child: docs.when(
        loading: () => const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        error: (e, _) => AppErrorState(title: 'Could not load documents', description: errorText(e), onRetry: _refresh),
        data: (list) => list.isEmpty
            ? const AppEmptyState(icon: LucideIcons.fileText, title: 'No notary documents yet', description: 'Upload affidavits, agreements and other notarised papers for this customer.')
            : Column(children: [for (final d in list) _DocRow(doc: d, busy: _busy, onView: () => _view(d), onRemove: () => _remove(d))]),
      ),
    );
  }
}

class _DocRow extends StatelessWidget {
  const _DocRow({required this.doc, required this.busy, required this.onView, required this.onRemove});
  final NotaryDocument doc;
  final bool busy;
  final VoidCallback onView;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final meta = [formatFileSize(doc.sizeBytes), if (doc.createdAt != null) _date.format(doc.createdAt!)].join('  ·  ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(doc.isPdf ? LucideIcons.fileText : LucideIcons.image, size: 22, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(doc.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                AppBadge(label: doc.category.label),
                Text(meta, style: muted),
              ]),
              if (doc.note != null && doc.note!.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(doc.note!, maxLines: 3, overflow: TextOverflow.ellipsis, style: muted)),
            ]),
          ),
        ]),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          AppButton(size: AppButtonSize.sm, variant: AppButtonVariant.secondary, icon: LucideIcons.externalLink, label: 'View', onPressed: busy ? null : onView),
          AppButton(size: AppButtonSize.sm, variant: AppButtonVariant.dangerOutlined, icon: LucideIcons.trash2, label: 'Remove', onPressed: busy ? null : onRemove),
        ]),
        const Divider(height: 16),
      ]),
    );
  }
}
