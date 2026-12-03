import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/network/api_client.dart';
import '../../core/ui/app_badge.dart';
import '../../core/ui/app_empty_state.dart';

/// Permission names for the ops screens. Mirrors `server/src/security/permissions.js`; it only hides controls,
/// the server enforces every permission.
abstract final class OpsPermission {
  static const riskRead = 'risk.read';
  static const riskManage = 'risk.manage';
  static const paymentsReverse = 'payments.reverse';
  static const accountingRead = 'accounting.read';
  static const accountingManage = 'accounting.manage';
  static const configManage = 'config.manage';
  static const auditRead = 'audit.read';
  static const staffManage = 'staff.manage';
  static const agentsManage = 'agents.manage';
  static const loansRead = 'loans.read';
}

const _opsPermissions = <String, Set<String>>{
  'super_admin': {
    OpsPermission.riskRead, OpsPermission.riskManage, OpsPermission.paymentsReverse, OpsPermission.accountingRead,
    OpsPermission.accountingManage, OpsPermission.configManage, OpsPermission.auditRead, OpsPermission.staffManage,
    OpsPermission.agentsManage, OpsPermission.loansRead,
  },
  // config.manage and staff.manage are super_admin only.
  'admin': {
    OpsPermission.riskRead, OpsPermission.riskManage, OpsPermission.paymentsReverse, OpsPermission.accountingRead,
    OpsPermission.accountingManage, OpsPermission.auditRead, OpsPermission.agentsManage, OpsPermission.loansRead,
  },
  'underwriter': {OpsPermission.riskRead, OpsPermission.loansRead},
  'support': {OpsPermission.loansRead},
};

/// Whether [role] holds [permission] (display only). Unknown roles hold nothing.
bool opsCan(String? role, String permission) => _opsPermissions[role]?.contains(permission) ?? false;

const _opsMessages = {
  'RISK_BLOCKED': 'This application matches a blocking watchlist entry.',
  'CHARGEBACK_EXISTS': 'A chargeback was already opened for that payment.',
  'ALREADY_RESOLVED': 'That was already resolved.',
  'INVALID_CODE': 'That code is not correct.',
  'TWO_FACTOR_NOT_SET_UP': 'Start two-factor setup first.',
  'TWO_FACTOR_ALREADY_ENABLED': 'Two-factor sign-in is already on.',
  'TWO_FACTOR_NOT_ENABLED': 'Two-factor sign-in is not on.',
};

/// Copy for a failed ops call: ops-specific codes first, then the shared client messages.
String opsError(Object e) {
  if (e is! ApiException) return 'Could not load. Please try again.';
  return _opsMessages[e.code] ?? e.message;
}

final _dayFmt = DateFormat('yyyy-MM-dd');
String ymd(DateTime d) => _dayFmt.format(d);
final _stampFmt = DateFormat('d MMM y, h:mm a');
String stamp(DateTime? d) => d == null ? '—' : _stampFmt.format(d.toLocal());
DateTime? parseTime(Object? v) => v is String ? DateTime.tryParse(v) : null;

/// Shows a spinner, a retry, or the data. One wrapper so every ops screen fails the same way.
class OpsBody<T> extends StatelessWidget {
  const OpsBody({super.key, required this.value, required this.onRetry, required this.data});

  final AsyncValue<T> value;
  final VoidCallback onRetry;
  final Widget Function(T) data;

  @override
  Widget build(BuildContext context) => value.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(
          child: SingleChildScrollView(
            child: AppErrorState(description: opsError(e), onRetry: onRetry, retryLabel: 'Retry'),
          ),
        ),
        data: data,
      );
}

class OpsSection extends StatelessWidget {
  const OpsSection(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Row(children: [
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ]),
      );
}

class OpsRow extends StatelessWidget {
  const OpsRow(this.label, this.value, {super.key, this.bold = false});
  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Flexible(child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
        const SizedBox(width: 12),
        Flexible(
          child: Text(value,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: bold ? FontWeight.w700 : FontWeight.w500, color: theme.colorScheme.onSurface)),
        ),
      ]),
    );
  }
}

/// Small status chip: the shared [AppBadge] with a tone.
class OpsChip extends StatelessWidget {
  const OpsChip(this.text, {super.key}) : tone = AppBadgeTone.info;
  const OpsChip.good(this.text, {super.key}) : tone = AppBadgeTone.success;
  const OpsChip.warn(this.text, {super.key}) : tone = AppBadgeTone.warning;
  const OpsChip.bad(this.text, {super.key}) : tone = AppBadgeTone.danger;
  final String text;
  final AppBadgeTone tone;

  @override
  Widget build(BuildContext context) => AppBadge(label: text, tone: tone);
}
/// Asks for a reason (5–300 characters, as the server requires). Returns it, or null when cancelled.
Future<String?> askReason(BuildContext context, {required String title, String confirm = 'Confirm', String hint = 'Reason (kept in the audit trail)'}) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, maxLength: 300, maxLines: 3, decoration: InputDecoration(labelText: hint), onChanged: (_) => set(() {})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: c.text.trim().length >= 5 ? () => Navigator.pop(ctx, c.text.trim()) : null, child: Text(confirm)),
        ],
      ),
    ),
  );
}

void opsToast(BuildContext context, String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// Fetches a non-JSON (CSV) response with the admin's token. The shared [ApiClient] only decodes JSON.
abstract interface class TextFetcher {
  Future<String> fetch(String path, {Map<String, String>? query});
}

class ApiTextFetcher implements TextFetcher {
  ApiTextFetcher(this._api, [http.Client? client]) : _http = client ?? http.Client();
  final ApiClient _api;
  final http.Client _http;

  @override
  Future<String> fetch(String path, {Map<String, String>? query}) async {
    final token = await _api.tokenProvider();
    if (token == null) throw ApiException(401, 'UNAUTHENTICATED');
    var uri = Uri.parse('${_api.baseUrl}$path');
    if (query != null && query.isNotEmpty) uri = uri.replace(queryParameters: query);
    try {
      final res = await _http.get(uri, headers: {'Authorization': 'Bearer $token'}).timeout(_api.timeout);
      if (res.statusCode >= 200 && res.statusCode < 300) return res.body;
      throw ApiException(res.statusCode, 'INTERNAL');
    } on http.ClientException {
      throw ApiException(0, 'NETWORK');
    }
  }
}

final textFetcherProvider = Provider<TextFetcher>((ref) => ApiTextFetcher(ref.watch(apiClientProvider)));

/// Shows CSV text in a dialog with a copy button (no file plugin is installed in the admin app).
Future<void> showCsvDialog(BuildContext context, String title, String csv) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 560, child: SingleChildScrollView(child: SelectableText(csv, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)))),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: csv));
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Copy and close'),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );

/// Runs [action], toasts a failure with [opsError], and returns whether it succeeded.
Future<bool> opsRun(BuildContext context, Future<void> Function() action, {String? success}) async {
  try {
    await action();
    if (success != null && context.mounted) opsToast(context, success);
    return true;
  } on ApiException catch (e) {
    if (context.mounted) opsToast(context, opsError(e));
    return false;
  }
}
