import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_semantic_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/ui/index.dart';
import '../../domain/loan_models.dart';

final _when = DateFormat('d MMM y, h:mm a');

/// How each KYC document is shown (archive: KycDocumentsVerificationPanel).
typedef _Kind = ({String label, String tag, IconData icon});
const Map<String, _Kind> _kinds = {
  'aadhaar': (label: 'Aadhaar Card', tag: 'Photo ID / e-KYC', icon: LucideIcons.idCard),
  'pan': (label: 'PAN Card', tag: 'Income / Tax ID', icon: LucideIcons.creditCard),
  'selfie': (label: 'Applicant Photo', tag: 'Live selfie', icon: LucideIcons.camera),
  'signature': (label: 'Signature', tag: 'Applicant signature', icon: LucideIcons.signature),
  'asset': (label: 'Property / Asset Document', tag: 'High-value collateral', icon: LucideIcons.landmark),
};

String _size(int bytes) => bytes < 1024 * 1024 ? '${(bytes / 1024).round()} KB' : '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';

/// Panel chrome shared by both panels: icon + title + badge header, body, footer status bar.
class _Panel extends StatelessWidget {
  const _Panel({required this.icon, required this.title, this.badge, required this.body, required this.footer, required this.done});

  final IconData icon;
  final String title;
  final Widget? badge;
  final Widget body;
  final String footer;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final app = context.appColors;
    final footerColor = done ? app.onSuccessContainer : cs.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(12)),
                child: Icon(icon, color: cs.onPrimaryContainer, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
              if (badge != null) ...[const SizedBox(width: 8), Flexible(child: badge!)],
            ]),
          ),
          const Divider(),
          Padding(padding: const EdgeInsets.all(16), child: body),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: done ? app.successContainer.withValues(alpha: 0.6) : cs.surfaceContainerLow,
              border: Border(top: BorderSide(color: cs.outlineVariant)),
            ),
            child: Row(children: [
              Icon(done ? LucideIcons.circleCheck : LucideIcons.clock, size: 18, color: footerColor),
              const SizedBox(width: 8),
              Expanded(child: Text(footer, style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600, color: footerColor))),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Two columns on wide screens, one on phones.
Widget _grid(List<Widget> cards) => LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 600;
      return Wrap(spacing: 12, runSpacing: 12, children: [for (final w in cards) SizedBox(width: wide ? (c.maxWidth - 12) / 2 : c.maxWidth, child: w)]);
    });

/// The customer's KYC uploads, one card per required document. [onView] is null for roles without `pii.read`.
class KycDocumentsPanel extends StatelessWidget {
  const KycDocumentsPanel(this.d, {super.key, this.onView});

  final LoanDetail d;
  final void Function(LoanDocument doc)? onView;

  @override
  Widget build(BuildContext context) {
    final latest = <String, LoanDocument>{for (final doc in d.documents) if (doc.state != 'superseded') doc.kind: doc};
    final kinds = ['aadhaar', 'pan', 'selfie', 'signature', if (d.assetDocRequired || latest.containsKey('asset')) 'asset'];
    final required = kinds.length;
    final uploaded = kinds.where(latest.containsKey).length;
    final all = uploaded == required;
    final verified = d.checklist.kycVerified;
    return _Panel(
      icon: LucideIcons.shieldCheck,
      title: 'KYC Documents',
      badge: AppBadge(label: '$uploaded/$required FILES', tone: all ? AppBadgeTone.success : AppBadgeTone.warning, icon: all ? LucideIcons.check : LucideIcons.clock),
      body: _grid([for (final k in kinds) _KycCard(kind: _kinds[k]!, doc: latest[k], returned: d.returns.any((r) => r.field == k), onView: onView)]),
      done: verified,
      footer: verified ? 'KYC documents verified' : (all ? 'Documents pending verification by the loan officer' : 'Waiting for the customer to upload ${required - uploaded} more'),
    );
  }
}

class _KycCard extends StatelessWidget {
  const _KycCard({required this.kind, required this.doc, required this.returned, required this.onView});

  final _Kind kind;
  final LoanDocument? doc;
  final bool returned;
  final void Function(LoanDocument doc)? onView;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final up = doc != null;
    final (badge, tone, icon) = returned
        ? ('SENT BACK', AppBadgeTone.warning, LucideIcons.undo2)
        : up
            ? ('UPLOADED', AppBadgeTone.success, LucideIcons.check)
            : ('PENDING', AppBadgeTone.neutral, LucideIcons.circleAlert);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: up ? cs.surfaceContainerLowest : cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: up ? cs.primaryContainer : cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(12)),
            child: Icon(kind.icon, color: up ? cs.onPrimaryContainer : cs.onSurfaceVariant, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(kind.label, style: theme.textTheme.titleSmall),
              const SizedBox(height: 2),
              Text(kind.tag, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          AppBadge(label: badge, tone: tone, icon: icon),
          Text(
            up ? '${doc!.mime.split('/').last.toUpperCase()} · ${_size(doc!.sizeBytes)}' : 'Not uploaded yet',
            style: AppFont.mono(fontSize: 12, color: up ? cs.onSurface : cs.onSurfaceVariant),
          ),
        ]),
        if (up && onView != null) ...[
          const SizedBox(height: 12),
          AppButton(
            label: 'View ${kind.label}',
            icon: LucideIcons.eye,
            variant: AppButtonVariant.secondary,
            size: AppButtonSize.sm,
            expanded: true,
            onPressed: () => onView!(doc!),
          ),
        ],
      ]),
    );
  }
}

/// e-Sign evidence (archive: AgreementVerificationPanel): when the customer signed, the hash of the Key Fact Statement
/// they signed, and the PDFs the server generated for this loan.
class AgreementPanel extends StatelessWidget {
  const AgreementPanel({super.key, required this.d, required this.documents, required this.onOpen, this.onRetry});

  final LoanDetail d;
  final AsyncValue<List<GeneratedDocument>> documents;
  final void Function(GeneratedDocument doc) onOpen;

  /// Null for roles that may not re-queue a failed PDF.
  final void Function(GeneratedDocument doc)? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final signed = d.checklist.agreementSigned;
    return _Panel(
      icon: LucideIcons.fileSignature,
      title: 'e-Sign Evidence',
      badge: signed
          ? const AppBadge(label: 'SIGNED', tone: AppBadgeTone.success, icon: LucideIcons.check)
          : const AppBadge(label: 'NOT SIGNED', tone: AppBadgeTone.neutral),
      done: signed,
      footer: signed
          ? 'Signed by the customer with a mobile OTP${d.agreementSignedAt == null ? '' : ' on ${_when.format(d.agreementSignedAt!)}'}'
          : 'The customer reviews the Key Fact Statement and signs with a mobile OTP',
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!signed)
          Text(
            'Once the customer signs, the sanction letter PDF, its SHA-256 hash and the payout documents appear here.',
            style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
          ),
        if (d.agreementHash case final hash?) _HashBox(hash),
        if (signed) ...[
          const SizedBox(height: 16),
          Text('Documents', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          documents.when(
            loading: () => const LinearProgressIndicator(),
            error: (_, _) => Text('Could not load the documents.', style: theme.textTheme.bodySmall?.copyWith(color: cs.error)),
            data: (list) => list.isEmpty
                ? Text('Being prepared…', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant))
                : Column(children: [for (final g in list) _GeneratedRow(g, onOpen: onOpen, onRetry: onRetry)]),
          ),
        ],
      ]),
    );
  }
}

class _HashBox extends StatelessWidget {
  const _HashBox(this.hash);
  final String hash;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(color: cs.surfaceContainerLow, borderRadius: BorderRadius.circular(12), border: Border.all(color: cs.outlineVariant)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Key Fact Statement · SHA-256', style: theme.textTheme.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
            const SizedBox(height: 4),
            SelectableText(hash, style: AppFont.mono(fontSize: 12, color: cs.onSurface)),
          ]),
        ),
        IconButton(
          tooltip: 'Copy hash',
          icon: const Icon(LucideIcons.copy, size: 18),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: hash));
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Hash copied.')));
          },
        ),
      ]),
    );
  }
}

class _GeneratedRow extends StatelessWidget {
  const _GeneratedRow(this.g, {required this.onOpen, this.onRetry});

  final GeneratedDocument g;
  final void Function(GeneratedDocument doc) onOpen;
  final void Function(GeneratedDocument doc)? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tone = switch (g.status) {
      'active' => AppBadgeTone.success,
      'failed' || 'revoked' => AppBadgeTone.danger,
      _ => AppBadgeTone.warning,
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: cs.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.fileText, size: 18, color: cs.primary)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(g.title, style: theme.textTheme.titleSmall),
              Text(
                [g.serial, if (g.generatedAt != null) _when.format(g.generatedAt!)].join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ]),
          ),
        ]),
        const SizedBox(height: 4),
        Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          AppBadge(label: g.status.toUpperCase(), tone: tone),
          if (g.canOpen) TextButton(onPressed: () => onOpen(g), child: const Text('View')),
          if (g.status == 'failed' && onRetry != null) TextButton(onPressed: () => onRetry!(g), child: const Text('Retry')),
        ]),
      ]),
    );
  }
}
/// Shows an uploaded picture inside the app (pinch to zoom). The link is short-lived; nothing is cached on disk.
Future<void> showImageViewer(BuildContext context, {required String title, required Uri url}) => showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
            child: Row(children: [
              Expanded(child: Text(title, style: Theme.of(ctx).textTheme.titleSmall)),
              IconButton(tooltip: 'Close', icon: const Icon(LucideIcons.x), onPressed: () => Navigator.pop(ctx)),
            ]),
          ),
          const Divider(height: 1),
          Flexible(
            child: Container(
              color: Colors.black,
              constraints: const BoxConstraints(minHeight: 240),
              child: InteractiveViewer(
                maxScale: 5,
                child: Image.network(
                  url.toString(),
                  fit: BoxFit.contain,
                  loadingBuilder: (_, child, p) => p == null ? child : const Center(child: CircularProgressIndicator()),
                  errorBuilder: (_, _, _) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Could not load the picture. The link may have expired — close and open it again.',
                          textAlign: TextAlign.center, style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(color: Colors.white70)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
