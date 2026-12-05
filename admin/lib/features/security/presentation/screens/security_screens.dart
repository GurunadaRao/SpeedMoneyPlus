import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/ui/index.dart';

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
        builder: (dialogContext) => AppFormDialog(
          title: 'Save your recovery codes',
          cancelLabel: null,
          confirmLabel: 'I have saved them',
          onConfirm: () => Navigator.pop(dialogContext),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Each code works once if you lose your phone. They are shown only now.'),
            const SizedBox(height: AppSpacing.sm),
            SelectableText(codes.join('\n'), style: AppFont.mono(fontSize: 15)),
          ]),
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
      builder: (dialogContext) => StatefulBuilder(
        builder: (_, set) => AppFormDialog(
          title: 'Turn off two-factor sign-in?',
          confirmLabel: 'Turn off',
          destructive: true,
          onConfirm: RegExp(r'^\d{6}$').hasMatch(c.text.trim()) ? () => Navigator.pop(dialogContext, c.text.trim()) : null,
          content: AppTextField(label: 'Current 6-digit code', controller: c, keyboardType: TextInputType.number, maxLength: 6, onChanged: (_) => set(() {})),
        ),
      ),
    );
    if (code == null || !mounted) return;
    final ok = await opsRun(context, () => ref.read(securityRepositoryProvider).disable(code: code), success: 'Two-factor sign-in is off');
    if (ok) ref.invalidate(twoFactorStatusProvider);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return OpsBody<TwoFactorStatus>(
      value: ref.watch(twoFactorStatusProvider),
      onRetry: () => ref.invalidate(twoFactorStatusProvider),
      data: (s) => ListView(padding: const EdgeInsets.all(AppSpacing.md), children: [
        AppPanel(
          title: 'Two-factor sign-in',
          icon: LucideIcons.shieldCheck,
          trailing: s.enabled ? const OpsChip.good('On') : const OpsChip.warn('Off'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (s.enabled) ...[
              Text('Recovery codes left: ${s.recoveryCodesLeft}'),
              const SizedBox(height: AppSpacing.sm),
              AppButton(label: 'Turn off', variant: AppButtonVariant.dangerOutlined, onPressed: _busy ? null : _disable),
            ] else if (_setup == null) ...[
              const Text('Add a second step at sign-in using an authenticator app.'),
              const SizedBox(height: AppSpacing.sm),
              AppButton(label: 'Set up', isLoading: _busy, onPressed: _busy ? null : _start),
            ] else ...[
              const Text('In your authenticator app add an account with this key, then enter the 6-digit code it shows.'),
              const SizedBox(height: AppSpacing.xs),
              SelectableText(_setup!.secret, style: AppFont.mono(fontSize: 16, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface)),
              const SizedBox(height: AppSpacing.xxs),
              SelectableText(_setup!.otpauthUri, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: AppSpacing.sm),
              AppTextField(label: '6-digit code', controller: _code, keyboardType: TextInputType.number, maxLength: 6, onChanged: (_) => setState(() {})),
              const SizedBox(height: AppSpacing.sm),
              AppButton(label: 'Turn on', isLoading: _busy, onPressed: !_busy && RegExp(r'^\d{6}$').hasMatch(_code.text.trim()) ? _enable : null),
            ],
          ]),
        ),
      ]),
    );
  }
}

/// Super admin: reset a colleague's two-factor sign-in (for a lost phone and lost recovery codes).
class StaffSecurityScreen extends ConsumerWidget {
  const StaffSecurityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => OpsBody<List<StaffMember>>(
        value: ref.watch(staffProvider),
        onRetry: () => ref.invalidate(staffProvider),
        data: (list) => ListView(padding: const EdgeInsets.all(AppSpacing.md), children: [
          for (final m in list) _StaffCard(m),
          if (list.isEmpty) const AppEmptyState(icon: LucideIcons.users, title: 'No staff accounts.', description: 'Staff accounts appear here once created.'),
        ]),
      );
}

class _StaffCard extends ConsumerWidget {
  const _StaffCard(this.m);
  final StaffMember m;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return AppCard(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(m.name.isEmpty ? m.email : m.name, style: theme.textTheme.titleSmall),
            const SizedBox(height: AppSpacing.xxs),
            Text('${m.email} · ${m.role} · ${m.status}', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ]),
        ),
        const SizedBox(width: AppSpacing.xs),
        AppButton(
          label: 'Reset 2FA',
          variant: AppButtonVariant.ghost,
          onPressed: () async {
            final reason = await askReason(context, title: 'Reset two-factor for ${m.email}?', confirm: 'Reset');
            if (reason == null || !context.mounted) return;
            await opsRun(context, () => ref.read(securityRepositoryProvider).resetTwoFactor(m.id, reason), success: 'Two-factor reset');
          },
        ),
      ]),
    );
  }
}
