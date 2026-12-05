import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/app_state_view.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../loans/presentation/widgets/loan_ui.dart';
import '../../domain/inbox_repository.dart';
import '../inbox_providers.dart';

final _day = DateFormat('d MMM y');
String _when(DateTime? d) => d == null ? '' : _day.format(d);

void _back(BuildContext context) => context.canPop() ? context.pop() : context.go(AppRoutes.profile);

/// Messages about the customer's loan and payments, newest first.
class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  Future<void> _markAll(WidgetRef ref) async {
    try {
      await ref.read(inboxRepositoryProvider).markAllRead();
      ref.invalidate(notificationsProvider);
    } on ApiException catch (e) {
      AppToast.error(e.message);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(notificationsProvider);
    final unread = value.asData?.value.unread ?? 0;
    return FlowScaffold(
      title: 'Notifications',
      onBack: () => _back(context),
      trailing: unread > 0 ? TextButton(onPressed: () => _markAll(ref), child: const Text('Mark all read')) : null,
      children: [
        AsyncBody<NotificationFeed>(
          value: value,
          onRetry: () => ref.invalidate(notificationsProvider),
          data: (feed) => feed.items.isEmpty
              ? const EmptyState(icon: LucideIcons.bell, kind: AppStateKind.emptyInbox, title: 'No notifications yet', message: 'Updates about your loan and payments appear here.')
              : Panel(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Column(children: [
                    for (final (i, n) in feed.items.indexed) ...[
                      if (i > 0) const Divider(height: 1, color: LoanStyle.line),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(n.read ? LucideIcons.bell : LucideIcons.bellDot, color: n.read ? AppColors.textMuted : AppColors.primary),
                        title: Text(n.title, style: LoanStyle.heading),
                        subtitle: Text('${n.body}\n${_when(n.createdAt)}', style: LoanStyle.body),
                        isThreeLine: true,
                        onTap: n.loanId == null ? null : () => context.push(AppRoutes.loan(n.loanId!)),
                      ),
                    ],
                  ]),
                ),
        ),
      ],
    );
  }
}

/// Opens one of the customer's generated papers (a short-lived signed link) in the phone's PDF viewer.
Future<void> openLoanDocument(WidgetRef ref, LoanDocument d) async {
  try {
    final url = await ref.read(inboxRepositoryProvider).documentLink(d.docId);
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) AppToast.error('Could not open the document.');
  } on ApiException catch (e) {
    AppToast.error(e.message);
  }
}

/// Agreements, EMI invoices and other papers for one loan. A revoked paper cannot be opened.
class LoanDocumentsScreen extends ConsumerWidget {
  const LoanDocumentsScreen({super.key, required this.loanId});
  final String loanId;

  Future<void> _open(WidgetRef ref, LoanDocument d) => openLoanDocument(ref, d);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(loanDocumentsProvider(loanId));
    return FlowScaffold(
      title: 'Documents',
      subtitle: 'Your sanction letter, disbursement invoice, EMI invoices and NOC for this loan.',
      onBack: () => context.canPop() ? context.pop() : context.go(AppRoutes.loan(loanId)),
      children: [
        AsyncBody<List<LoanDocument>>(
          value: value,
          onRetry: () => ref.invalidate(loanDocumentsProvider(loanId)),
          data: (docs) => docs.isEmpty
              ? const EmptyState(icon: LucideIcons.fileText, kind: AppStateKind.emptyDocuments, title: 'No documents yet', message: 'Papers appear here as your loan moves forward.')
              : Panel(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Column(children: [
                    for (final (i, d) in docs.indexed) ...[
                      if (i > 0) const Divider(height: 1, color: LoanStyle.line),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(LucideIcons.fileText, color: AppColors.primary),
                        title: Text(d.title, style: LoanStyle.heading),
                        subtitle: Text([if (d.serial != null) d.serial!, _when(d.generatedAt)].where((s) => s.isNotEmpty).join(' · '), style: LoanStyle.body),
                        trailing: d.canOpen
                            ? const Icon(LucideIcons.download, size: 20, color: AppColors.primary)
                            : StatusBadge(d.status == 'revoked' ? 'Withdrawn' : 'Preparing', tone: d.status == 'revoked' ? Tone.negative : Tone.warning),
                        onTap: d.canOpen ? () => _open(ref, d) : null,
                      ),
                    ],
                  ]),
                ),
        ),
      ],
    );
  }
}
