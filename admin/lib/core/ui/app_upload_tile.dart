import 'package:material_ui/material_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/app_semantic_colors.dart';
import '../theme/app_tokens.dart';
import 'app_card.dart';

enum AppUploadStatus { notUploaded, uploading, uploaded }

/// One document in a KYC checklist. State is shown with an icon and words (not colour alone). The whole row
/// opens the document when it is uploaded, or starts the upload when it is not; secondary actions (view,
/// replace, remove) are in a 48 dp overflow menu. No tag chips, no tiny file names.
class AppUploadTile extends StatelessWidget {
  final String title;

  /// Shown while nothing is uploaded, e.g. "Front and back, clear photo".
  final String? hint;
  final AppUploadStatus status;

  /// Shown once uploaded.
  final String? fileName;
  final IconData icon;
  final VoidCallback? onUpload;
  final VoidCallback? onView;
  final VoidCallback? onRemove;

  const AppUploadTile({
    super.key,
    required this.title,
    this.hint,
    required this.status,
    this.fileName,
    this.icon = LucideIcons.fileText,
    this.onUpload,
    this.onView,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final Widget leading = switch (status) {
      AppUploadStatus.uploaded =>
        Icon(LucideIcons.checkCircle2, color: context.appColors.success, semanticLabel: 'Uploaded'),
      AppUploadStatus.uploading => const SizedBox(
          width: AppIconSize.lg,
          height: AppIconSize.lg,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      AppUploadStatus.notUploaded => Icon(icon, color: cs.onSurfaceVariant),
    };

    final String subtitle = switch (status) {
      AppUploadStatus.uploaded => fileName ?? 'Uploaded',
      AppUploadStatus.uploading => 'Uploading…',
      AppUploadStatus.notUploaded => hint ?? 'Not uploaded',
    };

    final Widget? trailing = switch (status) {
      AppUploadStatus.uploading => null,
      AppUploadStatus.notUploaded => TextButton(onPressed: onUpload, child: const Text('Upload')),
      AppUploadStatus.uploaded => PopupMenuButton<String>(
          tooltip: 'Options for $title',
          icon: const Icon(LucideIcons.ellipsisVertical),
          onSelected: (v) {
            switch (v) {
              case 'view':
                onView?.call();
              case 'replace':
                onUpload?.call();
              case 'remove':
                onRemove?.call();
            }
          },
          itemBuilder: (_) => [
            if (onView != null) const PopupMenuItem(value: 'view', child: Text('View')),
            if (onUpload != null) const PopupMenuItem(value: 'replace', child: Text('Replace')),
            if (onRemove != null) const PopupMenuItem(value: 'remove', child: Text('Remove')),
          ],
        ),
    };

    return AppCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        leading: leading,
        title: Text(title),
        subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: trailing,
        onTap: switch (status) {
          AppUploadStatus.uploaded => onView,
          AppUploadStatus.notUploaded => onUpload,
          AppUploadStatus.uploading => null,
        },
      ),
    );
  }
}
