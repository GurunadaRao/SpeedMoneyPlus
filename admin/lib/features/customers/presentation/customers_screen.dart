import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/auth/admin_permissions.dart';
import '../../../core/format/money.dart';
import '../../../core/network/api_client.dart' show ApiException;
import '../../../core/router/app_routes.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/ui/index.dart';
import '../../../core/widgets/async_view.dart';
import '../../auth/presentation/auth_providers.dart';
import '../../loans/presentation/screens/loans_queue_screen.dart' show ApplicationCard;
import '../../loans/presentation/widgets/loan_dialogs.dart' show showReasonDialog;
import '../../notary/presentation/notary_section.dart';
import '../data/customers_repository.dart';
import '../domain/customer_models.dart';

final _joined = DateFormat('d MMM yyyy');

/// Account states a customer passes through, for the filter chips and the status pill. "All" leaves archived customers
/// out; the Archived chip lists them (with legacy "erased" ones, shown by their own pill).
const customerStatuses = {'onboarding': 'Onboarding', 'pending_kyc': 'Ready to apply', 'active': 'Active', 'suspended': 'Suspended', 'abandoned': 'Abandoned', 'archived': 'Archived'};

/// Accounts that can no longer sign in: no account controls are offered for them.
const closedStatuses = {'archived', 'erased'};

/// "User Master Ledger" (archive: AdminUsersScreen): exact 10-digit phone lookup, status chips, customer cards, paging.
class CustomersScreen extends ConsumerStatefulWidget {
  const CustomersScreen({super.key});

  @override
  ConsumerState<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends ConsumerState<CustomersScreen> {
  final _phone = TextEditingController();
  String? _status;
  final _items = <CustomerItem>[];
  int? _cursor;
  bool _loading = true;
  bool _more = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load({bool append = false}) async {
    final phone = _phone.text.length == 10 ? _phone.text : null;
    setState(() {
      _loading = true;
      _error = null;
      if (!append) {
        _items.clear();
        _cursor = null;
      }
    });
    try {
      final page = await ref.read(customersRepositoryProvider).list(status: phone == null ? _status : null, phone: phone, cursor: append ? _cursor : null);
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _cursor = page.nextCursor;
        _more = page.nextCursor != null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 24.0;
    return Column(children: [
      Container(
        color: Theme.of(context).colorScheme.surfaceContainerLowest,
        padding: EdgeInsets.fromLTRB(pad, 12, pad, 12),
        child: Column(children: [
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
            onChanged: (v) {
              if (v.length == 10 || v.isEmpty) _load();
              setState(() {});
            },
            decoration: InputDecoration(
              hintText: 'Look up by 10-digit mobile number',
              prefixIcon: const Icon(LucideIcons.search, size: 18),
              suffixIcon: _phone.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(LucideIcons.x, size: 16),
                      tooltip: 'Clear',
                      onPressed: () {
                        _phone.clear();
                        _load();
                      },
                    ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 44,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              _chip('All', null),
              _chip(customerStatuses['archived']!, 'archived'), // right after All, so it is always in view
              for (final e in customerStatuses.entries)
                if (e.key != 'archived') _chip(e.value, e.key),
            ]),
          ),
        ]),
      ),
      const Divider(),
      Expanded(
        child: _error != null && _items.isEmpty
            ? Center(child: SingleChildScrollView(child: AppErrorState(description: errorText(_error!), onRetry: _load, retryLabel: 'Retry')))
            : _loading && _items.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _load,
                    child: _items.isEmpty
                        ? ListView(children: const [
                            SizedBox(height: 80),
                            AppEmptyState(icon: LucideIcons.users, title: 'No customers found', description: 'Try another number or status filter.'),
                          ])
                        : ListView.builder(
                            padding: EdgeInsets.all(pad),
                            itemCount: _items.length + (_more ? 1 : 0),
                            itemBuilder: (context, i) => i == _items.length
                                ? Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: _loading ? const Center(child: CircularProgressIndicator()) : AppButton(label: 'Load more', variant: AppButtonVariant.secondary, onPressed: () => _load(append: true)),
                                  )
                                : CustomerCard(item: _items[i], onTap: () => context.go(AppRoutes.customer(_items[i].uid))),
                          ),
                  ),
      ),
    ]);
  }

  Widget _chip(String label, String? value) => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Text(label),
          selected: _status == value,
          showCheckmark: false,
          selectedColor: Theme.of(context).colorScheme.primaryContainer,
          onSelected: (_) {
            setState(() => _status = value);
            _load();
          },
        ),
      );
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.status, {super.key});

  final String? status;

  @override
  Widget build(BuildContext context) {
    final tone = switch (status) {
      'active' || 'pending_kyc' => AppBadgeTone.success,
      'suspended' || 'erased' => AppBadgeTone.danger,
      'archived' => AppBadgeTone.neutral,
      'onboarding' => AppBadgeTone.warning,
      _ => AppBadgeTone.neutral,
    };
    return AppBadge(label: (customerStatuses[status] ?? humanize(status ?? 'unknown')).toUpperCase(), tone: tone);
  }
}

class CustomerCard extends StatelessWidget {
  const CustomerCard({super.key, required this.item, required this.onTap});

  final CustomerItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppCard(
        onTap: onTap,
        child: Row(children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: cs.secondary,
            child: Text(item.displayName[0].toUpperCase(), style: theme.textTheme.titleSmall?.copyWith(color: cs.onSecondary)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
              const SizedBox(height: 2),
              Text([item.phoneMasked, item.emailMasked].whereType<String>().join('  ·  '),
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              if (item.createdAt != null) Text('Joined ${_joined.format(item.createdAt!)}', style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
          const SizedBox(width: 8),
          StatusPill(item.accountStatus),
          const SizedBox(width: 4),
          Icon(LucideIcons.chevronRight, size: 16, color: cs.onSurfaceVariant),
        ]),
      ),
    );
  }
}
/// "Customer Profile Dossier" (archive: AdminUserDetailScreen + customer_dossier sections).
class CustomerDossierScreen extends ConsumerStatefulWidget {
  const CustomerDossierScreen({super.key, required this.uid});

  final String uid;

  @override
  ConsumerState<CustomerDossierScreen> createState() => _CustomerDossierScreenState();
}

class _CustomerDossierScreenState extends ConsumerState<CustomerDossierScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() op, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await op();
      ref.invalidate(customerDossierProvider(widget.uid));
      if (mounted) AppToast.success(context, done);
    } catch (e) {
      if (mounted) AppToast.error(context, errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleAccess(CustomerItem c) async {
    final suspend = !c.suspended;
    final reason = await showReasonDialog(
      context,
      title: suspend ? 'Suspend this customer?' : 'Reactivate this customer?',
      label: 'Reason (kept in the audit trail)',
      confirmLabel: suspend ? 'Suspend' : 'Reactivate',
      destructive: suspend,
    );
    if (reason != null) await _run(() => ref.read(customersRepositoryProvider).setAccess(c.uid, suspend: suspend, reason: reason), suspend ? 'Customer suspended.' : 'Customer reactivated.');
  }

  Future<void> _archive(CustomerItem c) async {
    final reason = await showArchiveDialog(context, name: c.displayName);
    if (reason == null || !mounted) return;
    final repo = ref.read(customersRepositoryProvider);
    try {
      await repo.archive(c.uid, reason: reason);
      ref.invalidate(customerDossierProvider(widget.uid));
      if (mounted) AppToast.success(context, 'Customer archived.');
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.code != 'OPEN_LOAN_EXISTS') return AppToast.error(context, e.message);
      // The customer has an open loan: say what force archive does to it, then retry with force.
      final force = await showAppConfirmDialog(
        context,
        title: 'Force archive this customer?',
        message: '${c.displayName} still has an open loan.\n\n'
            '• If it has not been paid out yet, the application is cancelled.\n'
            '• If money has been paid out, the loan stays open with its dues, but the customer can no longer sign in '
            'or pay in the app. Agents can still collect.\n\n'
            'All records are kept. Their sign-in cannot be restored.',
        confirmLabel: 'Force archive',
        destructive: true,
      );
      if (force) await _run(() => repo.archive(c.uid, reason: reason, force: true), 'Customer archived (force archive).');
    } catch (e) {
      if (mounted) AppToast.error(context, errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final dossier = ref.watch(customerDossierProvider(widget.uid));
    final role = ref.watch(adminProfileProvider).value?.role;
    final canManage = roleCan(role, AdminPermission.usersManage);
    final canNotary = roleCan(role, AdminPermission.notaryManage);
    return AsyncView<CustomerDossier>(
      value: dossier,
      onRetry: () => ref.invalidate(customerDossierProvider(widget.uid)),
      data: (d) {
        final c = d.customer;
        return ListView(padding: const EdgeInsets.all(16), children: [
          if (_busy) const LinearProgressIndicator(minHeight: 3),
          _Card(
            child: Row(children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: Theme.of(context).colorScheme.primary,
                child: Text(c.displayName[0].toUpperCase(), style: Theme.of(context).textTheme.titleLarge?.copyWith(color: Theme.of(context).colorScheme.onPrimary)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c.displayName, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text([c.phoneMasked, c.emailMasked].whereType<String>().join('  ·  '), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 6),
                  StatusPill(c.accountStatus),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          AppTileGrid(
            children: [
              _Stat('Loans', '${d.totalLoans}'),
              _Stat('Open', '${d.openLoans}'),
              _Stat('Outstanding', formatPaise(d.outstandingPaise)),
              _Stat('Repaid', formatPaise(d.paidPaise)),
            ],
          ),
          const SizedBox(height: 12),
          _Card(
            title: 'Profile',
            child: Column(children: [
              _Row('Date of birth', d.dob ?? '—'),
              _Row('Gender', d.gender == null ? '—' : humanize(d.gender!)),
              _Row('City', _orDash([d.city, d.state].whereType<String>().join(', '))),
              _Row('Pincode', d.pincode ?? '—'),
              if (c.createdAt != null) _Row('Joined', _joined.format(c.createdAt!)),
            ]),
          ),
          const SizedBox(height: 12),
          _Card(
            title: 'Loan Applications (${d.loans.length})',
            child: d.loans.isEmpty
                ? Text('No loan applications yet.', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant))
                : Column(children: [for (final l in d.loans) ApplicationCard(item: l, onTap: () => context.go(AppRoutes.request(l.loanId)))]),
          ),
          if (canNotary) ...[
            const SizedBox(height: 12),
            NotarySection(uid: c.uid),
          ],
          if (canManage && !closedStatuses.contains(c.accountStatus)) ...[
            const SizedBox(height: 12),
            _Card(
              title: 'Account Control',
              child: Wrap(spacing: 10, runSpacing: 10, children: [
                AppButton(
                  variant: AppButtonVariant.secondary,
                  onPressed: _busy ? null : () => _toggleAccess(c),
                  icon: c.suspended ? LucideIcons.userCheck : LucideIcons.userX,
                  label: c.suspended ? 'Reactivate' : 'Suspend',
                ),
                AppButton(
                  variant: AppButtonVariant.danger,
                  onPressed: _busy ? null : () => _archive(c),
                  icon: LucideIcons.archive,
                  label: 'Archive customer',
                ),
              ]),
            ),
          ],
        ]);
      },
    );
  }
}

String _orDash(String s) => s.isEmpty ? '—' : s;

/// Archiving removes sign-in for good: a reason plus typing ARCHIVE.
Future<String?> showArchiveDialog(BuildContext context, {required String name}) => showDialog<String>(
      context: context,
      builder: (ctx) {
        final reason = TextEditingController();
        final confirm = TextEditingController();
        return StatefulBuilder(builder: (ctx, setState) {
          final ok = reason.text.trim().length >= 5 && confirm.text == 'ARCHIVE';
          return AlertDialog(
            title: const Text('Archive this customer?'),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$name will no longer be able to sign in. Their profile, loans and documents are kept and stay visible '
                  'under the Archived filter. Their mobile number and email are freed: if they register again, they get a '
                  'new customer account.'),
              const SizedBox(height: 12),
              TextField(controller: reason, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Reason (at least 5 characters)')),
              const SizedBox(height: 8),
              TextField(controller: confirm, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Type ARCHIVE to confirm')),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                onPressed: ok ? () => Navigator.pop(ctx, reason.text.trim()) : null,
                child: const Text('Archive'),
              ),
            ],
          );
        });
      },
    );

class _Card extends StatelessWidget {
  const _Card({this.title, required this.child});

  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) => AppPanel(title: title, margin: EdgeInsets.zero, child: child);
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => AppStatTile(label: label, value: value);
}
class _Row extends StatelessWidget {
  const _Row(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Text(label, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(width: 12),
          Expanded(child: Text(value, textAlign: TextAlign.end, style: Theme.of(context).textTheme.titleSmall)),
        ]),
      );
}
