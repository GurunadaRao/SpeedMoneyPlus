import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/async_view.dart' show errorText;
import '../data/notary_repository.dart';
import '../domain/notary_models.dart';

/// Pick a file, name it, upload it. Closes with `true` once the document is stored; stays open on any problem.
Future<bool> showNotaryUploadDialog(BuildContext context, String uid) async =>
    await showDialog<bool>(context: context, barrierDismissible: false, builder: (dialogContext) => NotaryUploadDialog(uid: uid)) ?? false;

class NotaryUploadDialog extends ConsumerStatefulWidget {
  const NotaryUploadDialog({super.key, required this.uid});
  final String uid;

  @override
  ConsumerState<NotaryUploadDialog> createState() => _NotaryUploadDialogState();
}

class _NotaryUploadDialogState extends ConsumerState<NotaryUploadDialog> {
  final _title = TextEditingController();
  final _note = TextEditingController();
  NotaryFile? _file;
  NotaryCategory _category = NotaryCategory.affidavit;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    try {
      final f = await ref.read(notaryFilePickerProvider)();
      if (f != null && mounted) {
        setState(() {
          _file = f;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the file picker.');
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    final problem = validateNotaryUpload(file: _file, title: _title.text, note: _note.text);
    if (problem != null) return setState(() => _error = problem);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(notaryRepositoryProvider).upload(widget.uid, file: _file!, title: _title.text, category: _category, note: _note.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final file = _file;
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: const Text('Upload notary document'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : _pick,
                icon: const Icon(LucideIcons.paperclip, size: 18),
                label: Text(file == null ? 'Choose file (PDF, JPG, PNG)' : 'Change file'),
              ),
              if (file != null) ...[
                const SizedBox(height: 6),
                Text('${file.name} · ${formatFileSize(file.size)}', maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _title,
                enabled: !_busy,
                maxLength: 100,
                decoration: const InputDecoration(labelText: 'Title'),
              ),
              DropdownButtonFormField<NotaryCategory>(
                isExpanded: true,
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [for (final c in NotaryCategory.values) DropdownMenuItem(value: c, child: Text(c.label, overflow: TextOverflow.ellipsis))],
                onChanged: _busy ? null : (c) => setState(() => _category = c ?? _category),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                enabled: !_busy,
                maxLines: 2,
                maxLength: 300,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
              ),
              if (_error != null) Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
              if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
            onPressed: _busy ? null : _submit,
            child: Text(_busy ? 'Uploading…' : 'Upload'),
          ),
        ],
      ),
    );
  }
}
