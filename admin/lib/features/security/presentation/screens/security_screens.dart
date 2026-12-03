import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/ui/app_empty_state.dart';

import '../../../ops_common/ops_common.dart';
import '../../domain/security_models.dart';
import '../security_providers.dart';

/// The signed-in admin's two-factor sign-in (TOTP authenticator app plus one-time recovery codes).
class TwoFactorScreen extends ConsumerStatefulWidget {
  const TwoFactorScreen({super.key});

  @override
  ConsumerState<TwoFactorScreen> createState() => _TwoFactorScreenState();
}

class _TwoFactorScreenState extends ConsumerState<TwoFactorScreen> {
  TwoFactorSetup? _setup;
  final _code = TextEditingController();
  bool _busy = false;

  Future<void> _start() async {
    setState(() => _busy = true);
    try {
      final s = await ref.read(securityRepositoryProvider).setup();
      if (mounted) setState(() => _setup = s);
    } catch (e) {
      if (mounted) opsToast(context, opsError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _enable() async {
    setState(() => _busy = true);
    try {
      final codes = await ref.read(securityRepositoryProvider).enable(_code.text.trim());
      ref.invalidate(twoFactorStatusProvider);
      if (!mounted) return;
      setState(() {
        _setup = null;
        _code.clear();
      });
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Save your recovery codes'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Each code works once if you lose your phone. They are shown only now.'),
            const SizedBox(height: 12),
            SelectableText(codes.join('\n'), style: const TextStyle(fontFamily: 'monospace', fontSize: 15)),
          ]),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('I have saved them'))],
        ),
      );
    } catch (e) {
      if (mounted) opsToast(context, opsError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disable() async {
    final c = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Turn off two-factor sign-in?'),
          content: TextField(controller: c, decoration: const InputDecoration(labelText: 'Current 6-digit code'), keyboardType: TextInputType.number, maxLength: 6, onChanged: (_) => set(() {})),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(onPressed: RegExp(r'^\d{6}$').hasMatch(c.text.trim()) ? () => Navigator.pop(ctx, c.text.trim()) : null, child: const Text('Turn off')),
          ],
        ),
      ),
    );
    if (code == null || !mounted) return;
    final ok = await opsRun(context, () => ref.read(securityRepositoryProvider).disable(code: code), success: 'Two-factor sign-in is off');
    if (ok) ref.invalidate(twoFactorStatusProvider);
  }

  @override
  Widget build(BuildContext context) => OpsBody<TwoFactorStatus>(
        value: ref.watch(twoFactorStatusProvider),
        onRetry: () => ref.invalidate(twoFactorStatusProvider),
        data: (s) => ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Expanded(child: Text('Two-factor sign-in', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                  s.enabled ? const OpsChip.good('On') : const OpsChip.warn('Off'),
                ]),
                const SizedBox(height: 8),
                if (s.enabled) ...[
                  Text('Recovery codes left: ${s.recoveryCodesLeft}'),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: _busy ? null : _disable, child: const Text('Turn off')),
                ] else if (_setup == null) ...[
                  const Text('Add a second step at sign-in using an authenticator app.'),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _busy ? null : _start, child: const Text('Set up')),
                ] else ...[
                  const Text('In your authenticator app add an account with this key, then enter the 6-digit code it shows.'),
                  const SizedBox(height: 8),
                  SelectableText(_setup!.secret, style: const TextStyle(fontFamily: 'monospace', fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  SelectableText(_setup!.otpauthUri, style: const TextStyle(fontSize: 11)),
                  TextField(controller: _code, keyboardType: TextInputType.number, maxLength: 6, decoration: const InputDecoration(labelText: '6-digit code'), onChanged: (_) => setState(() {})),
                  FilledButton(onPressed: !_busy && RegExp(r'^\d{6}$').hasMatch(_code.text.trim()) ? _enable : null, child: const Text('Turn on')),
                ],
              ]),
            ),
          ),
        ]),
      );
}

/// Super admin: reset a colleague's two-factor sign-in (for a lost phone and lost recovery codes).
class StaffSecurityScreen extends ConsumerWidget {
  const StaffSecurityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => OpsBody<List<StaffMember>>(
        value: ref.watch(staffProvider),
        onRetry: () => ref.invalidate(staffProvider),
        data: (list) => ListView(padding: const EdgeInsets.all(16), children: [
          for (final m in list)
            Card(
              child: ListTile(
                title: Text(m.name.isEmpty ? m.email : m.name),
                subtitle: Text('${m.email} · ${m.role} · ${m.status}'),
                trailing: TextButton(
                  onPressed: () async {
                    final reason = await askReason(context, title: 'Reset two-factor for ${m.email}?', confirm: 'Reset');
                    if (reason == null || !context.mounted) return;
                    await opsRun(context, () => ref.read(securityRepositoryProvider).resetTwoFactor(m.id, reason), success: 'Two-factor reset');
                  },
                  child: const Text('Reset 2FA'),
                ),
              ),
            ),
          if (list.isEmpty) const AppEmptyState(icon: LucideIcons.users, title: 'No staff accounts.', description: 'Staff accounts appear here once created.'),
        ]),
      );
}
