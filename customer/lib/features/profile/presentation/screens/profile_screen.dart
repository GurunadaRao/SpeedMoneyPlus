import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/state/app_state.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../../security/presentation/biometric_provider.dart';
import '../../data/profile_repository.dart';

/// Full customer profile screen ported from `archive/sm-customer` and wired to Riverpod.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(profileProvider);
    final profile = profileAsync.asData?.value;
    final rawName = profile?.displayName.trim() ?? '';
    final fullName = (rawName.isNotEmpty && rawName != 'Applicant')
        ? rawName
        : (profile?.phone?.isNotEmpty == true ? profile!.phone! : 'Applicant');
    final location = profile?.locationLabel ?? 'India';

    return RefreshIndicator(
      onRefresh: () async {
        ref.invalidate(profileProvider);
        ref.invalidate(profileEditRequestProvider);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(
          horizontal: MediaQuery.sizeOf(context).width < 600 ? 16 : 28,
          vertical: 20,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _HeroHeader(
                  profile: profile,
                  fullName: fullName,
                  location: location,
                ),
                const SizedBox(height: 16),
                _ProfileDetailsSection(profile: profile),
                const SizedBox(height: 16),
                const _SecuritySettingsSection(),
                const SizedBox(height: 16),
                const _AboutAndLegalSection(),
                const SizedBox(height: 16),
                const _LogoutSection(),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HeroHeader extends StatelessWidget {
  const _HeroHeader({
    required this.profile,
    required this.fullName,
    required this.location,
  });

  final ProfileSummary? profile;
  final String fullName;
  final String location;

  @override
  Widget build(BuildContext context) {
    final photoUrl = profile?.photoUrl;
    return AppCard(
      padding: const EdgeInsets.all(20),
      radius: AppColors.radiusL,
      child: Column(
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 30,
                backgroundColor: AppColors.primarySubtle,
                backgroundImage: (photoUrl != null && photoUrl.isNotEmpty)
                    ? NetworkImage(photoUrl)
                    : null,
                child: (photoUrl == null || photoUrl.isEmpty)
                    ? const Icon(LucideIcons.user, color: AppColors.primary, size: 28)
                    : null,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      fullName,
                      style: AppFont.style(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppColors.primaryDark,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(LucideIcons.mapPin, size: 13, color: AppColors.textMuted),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            location,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppFont.style(fontSize: 12.5, color: AppColors.textSecondary),
                          ),
                        ),
                      ],
                    ),
                    if (profile?.phone != null && profile!.phone!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        profile!.phone!,
                        style: AppFont.style(fontSize: 12.5, color: AppColors.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 14),
          _EditAccessButton(profile: profile),
        ],
      ),
    );
  }
}

class _ProfileDetailsSection extends StatelessWidget {
  const _ProfileDetailsSection({required this.profile});

  final ProfileSummary? profile;

  String _fullAddress(ProfileSummary? p) {
    if (p == null) return 'Not provided';
    final parts = [
      p.addressLine,
      p.city,
      p.state,
      p.pincode,
    ].whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? 'Not provided' : parts.join(', ');
  }

  String _valueOrPlaceholder(String? v) =>
      (v != null && v.trim().isNotEmpty) ? v.trim() : 'Not provided';

  @override
  Widget build(BuildContext context) {
    final p = profile;

    return AppCard(
      padding: const EdgeInsets.all(20),
      radius: AppColors.radiusL,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.primarySubtle,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(LucideIcons.userCheck, size: 18, color: AppColors.primary),
              ),
              const SizedBox(width: 12),
              Text(
                'Personal & KYC Information',
                style: AppFont.style(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: AppColors.border),
          const SizedBox(height: 12),
          _DetailRow(icon: LucideIcons.user, label: 'First Name', value: _valueOrPlaceholder(p?.firstName)),
          _DetailRow(icon: LucideIcons.user, label: 'Last Name', value: _valueOrPlaceholder(p?.lastName)),
          _DetailRow(icon: LucideIcons.phone, label: 'Mobile Number', value: _valueOrPlaceholder(p?.phone)),
          _DetailRow(icon: LucideIcons.mail, label: 'Email Address', value: _valueOrPlaceholder(p?.email)),
          _DetailRow(icon: LucideIcons.calendar, label: 'Date of Birth', value: _valueOrPlaceholder(p?.dob)),
          _DetailRow(icon: LucideIcons.users, label: 'Gender', value: _valueOrPlaceholder(p?.gender)),
          _DetailRow(icon: LucideIcons.mapPin, label: 'Address', value: _fullAddress(p)),
          if (p?.employmentType != null && p!.employmentType!.isNotEmpty)
            _DetailRow(
              icon: LucideIcons.briefcase,
              label: 'Employment',
              value: '${p.employmentType!.toUpperCase()}'
                  '${(p.businessName != null && p.businessName!.isNotEmpty) ? ' (${p.businessName})' : ''}',
            ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: AppColors.textMuted),
          const SizedBox(width: 10),
          SizedBox(
            width: 112,
            child: Text(
              label,
              style: AppFont.style(fontSize: 12.5, color: AppColors.textSecondary),
            ),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: AppFont.style(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SecuritySettingsSection extends ConsumerWidget {
  const _SecuritySettingsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bio = ref.watch(biometricProvider);

    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      radius: AppColors.radiusL,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
            child: Text(
              'Account & Security',
              style: AppFont.style(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
                letterSpacing: -0.2,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: AppColors.primaryContainer.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(LucideIcons.fingerprint, size: 20, color: AppColors.primaryDark),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Screen Lock / Biometrics',
                        style: AppFont.style(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        !bio.available
                            ? 'Not available on this device'
                            : 'Unlock SpeedMoney with ${bio.label} or screen lock',
                        style: AppFont.style(fontSize: 12, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                Switch.adaptive(
                  value: bio.enabled,
                  activeTrackColor: AppColors.primary,
                  activeThumbColor: Colors.white,
                  onChanged: !bio.available || bio.authenticating
                      ? null
                      : (val) async {
                          final notifier = ref.read(biometricProvider.notifier);
                          final ok = await notifier.authenticate(
                            val
                                ? 'Enable ${bio.label} lock for SpeedMoney'
                                : 'Disable ${bio.label} lock for SpeedMoney',
                          );
                          if (!context.mounted) return;
                          if (ok) {
                            await notifier.setEnabled(val);
                            if (context.mounted) {
                              if (val) {
                                AppToast.success('Screen Lock enabled (${bio.label}).');
                              } else {
                                AppToast.info('Screen Lock disabled.');
                              }
                            }
                          } else {
                            AppToast.error('Biometric verification cancelled.');
                          }
                        },
                ),
              ],
            ),
          ),
          if (bio.enabled) ...[
            const Divider(height: 1, indent: 56),
            _ProfileNavButton(
              icon: LucideIcons.lock,
              title: 'Lock App Now',
              subtitle: 'Immediately require ${bio.label} to continue',
              onTap: () => ref.read(appSessionProvider.notifier).lockSession(),
            ),
          ],
        ],
      ),
    );
  }
}

class _AboutAndLegalSection extends StatelessWidget {
  const _AboutAndLegalSection();

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      radius: AppColors.radiusL,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
            child: Text(
              'About & Legal',
              style: AppFont.style(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
                letterSpacing: -0.2,
              ),
            ),
          ),
          _ProfileNavButton(
            icon: LucideIcons.bell,
            title: 'Notifications',
            subtitle: 'Updates about your loan and payments',
            onTap: () => context.push(AppRoutes.notifications),
          ),
          const Divider(height: 1, indent: 56),
          _ProfileNavButton(
            icon: LucideIcons.smartphone,
            title: 'About App',
            subtitle: 'Application details & developer info',
            onTap: () => context.push(AppRoutes.about),
          ),
          const Divider(height: 1, indent: 56),
          _ProfileNavButton(
            icon: LucideIcons.shieldCheck,
            title: 'Privacy Policy',
            subtitle: 'Data protection and customer privacy',
            onTap: () => context.push(AppRoutes.privacy),
          ),
          const Divider(height: 1, indent: 56),
          _ProfileNavButton(
            icon: LucideIcons.fileText,
            title: 'Terms & Conditions',
            subtitle: 'Digital lending service agreements',
            onTap: () => context.push(AppRoutes.terms),
          ),
          const Divider(height: 1, indent: 56),
          _ProfileNavButton(
            icon: LucideIcons.scale,
            title: 'Fair Practices Code',
            subtitle: 'Customer charter & grievance policy',
            onTap: () => context.push(AppRoutes.fairPracticesCode),
          ),
          const Divider(height: 1, indent: 56),
          _ProfileNavButton(
            icon: LucideIcons.landmark,
            title: 'Statutory Disclosures',
            subtitle: 'Digital lending compliance & lending partners',
            onTap: () => context.push(AppRoutes.rbiDisclosures),
          ),
        ],
      ),
    );
  }
}

class _LogoutSection extends ConsumerWidget {
  const _LogoutSection();

  Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('You will need to verify your mobile number again to sign back in.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Sign out', style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (ok == true) await ref.read(appSessionProvider.notifier).signOut();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      radius: AppColors.radiusL,
      onTap: () => _confirmSignOut(context, ref),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppColors.danger.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(LucideIcons.logOut, size: 19, color: AppColors.danger),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Log Out',
                  style: AppFont.style(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.danger,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Sign out of your SpeedMoney account',
                  style: AppFont.style(fontSize: 12, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          const Icon(LucideIcons.chevronRight, size: 18, color: AppColors.textMuted),
        ],
      ),
    );
  }
}

class _ProfileNavButton extends StatelessWidget {
  const _ProfileNavButton({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$title. $subtitle',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: AppColors.primaryContainer.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(icon, size: 19, color: AppColors.primaryDark),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppFont.style(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: AppFont.style(fontSize: 11.5, color: AppColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                const Icon(LucideIcons.chevronRight, size: 16, color: AppColors.textMuted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EditAccessButton extends ConsumerWidget {
  const _EditAccessButton({required this.profile});

  final ProfileSummary? profile;

  Future<void> _requestAccess(BuildContext context, WidgetRef ref) async {
    final request = await showModalBottomSheet<EditAccessRequest>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const _RequestReasonSheet(),
    );
    if (request == null || !context.mounted) return;
    try {
      await ref.read(profileRepositoryProvider).createEditRequest(fields: request.fields, category: request.category, reason: request.reason);
      ref.invalidate(profileEditRequestProvider);
      if (context.mounted) {
        AppToast.success('Request sent. We will notify you once it is reviewed.');
      }
    } on ApiException catch (e) {
      if (context.mounted) AppToast.error(e.message); // e.g. a request is already pending
    } catch (_) {
      if (context.mounted) {
        AppToast.error('Could not send your request. Please try again.');
      }
    }
  }

  String _note(ProfileEditRequestSummary r) {
    return switch (r.status) {
      ProfileEditStatus.pending => 'An admin will review your request.',
      ProfileEditStatus.approved => r.canEditNow && r.expiresAt != null
          ? 'Approved. Save changes before ${DateFormat('d MMM, h:mm a').format(r.expiresAt!)}.'
          : 'Approved. You can save one set of profile changes.',
      ProfileEditStatus.rejected => (r.adminRemarks ?? '').trim().isEmpty
          ? 'Your last request was declined.'
          : 'Declined: ${r.adminRemarks!.trim()}',
      ProfileEditStatus.used => 'Your profile was updated. Request access again to make another change.',
      ProfileEditStatus.none => 'Profile edits require admin approval.',
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final req = ref.watch(profileEditRequestProvider).asData?.value ?? const ProfileEditRequestSummary();
    final unlocked = profile != null && !profile!.locked;

    if (unlocked || req.canEditNow) {
      return Column(
        children: [
          PrimaryPillButton(
            label: 'Edit Profile',
            onPressed: () => context.push(AppRoutes.profileEdit),
          ),
          if (req.canEditNow) ...[
            const SizedBox(height: 6),
            Text(
              _note(req),
              textAlign: TextAlign.center,
              style: AppFont.style(fontSize: 11.5, color: AppColors.textSecondary),
            ),
          ],
        ],
      );
    }

    if (req.status == ProfileEditStatus.pending) {
      return Column(
        children: [
          const PrimaryPillButton(label: 'Awaiting Approval', onPressed: null),
          const SizedBox(height: 6),
          Text(
            _note(req),
            textAlign: TextAlign.center,
            style: AppFont.style(fontSize: 11.5, color: AppColors.textSecondary),
          ),
        ],
      );
    }

    return Column(
      children: [
        OutlinedButton.icon(
          onPressed: () => _requestAccess(context, ref),
          icon: const Icon(LucideIcons.lockKeyhole, size: 16),
          label: const Text('Request Edit Access'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(44),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppColors.radiusPill)),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _note(req),
          textAlign: TextAlign.center,
          style: AppFont.style(fontSize: 11.5, color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

/// What the customer asks to change, why (a category the admin can filter on), and in their own words.
typedef EditAccessRequest = ({List<String> fields, String category, String reason});

/// Chip label → the profile fields it unlocks (server: firstName, lastName, dob, gender, address).
const _editableGroups = {
  'Name': ['firstName', 'lastName'],
  'Date of birth': ['dob'],
  'Gender': ['gender'],
  'Address': ['address'],
};

/// Server reason categories (contact_change is not offered: phone/email are not editable here).
const _reasonCategories = {
  'name_correction': 'Name correction',
  'dob_correction': 'Date of birth correction',
  'relocation': 'Moved to a new address',
  'marriage': 'Marriage',
  'documentation': 'Match my documents',
  'other': 'Other',
};

class _RequestReasonSheet extends StatefulWidget {
  const _RequestReasonSheet();

  @override
  State<_RequestReasonSheet> createState() => _RequestReasonSheetState();
}

class _RequestReasonSheetState extends State<_RequestReasonSheet> {
  final _controller = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  final _groups = <String>{};
  String? _category;
  String? _choiceError;

  void _send() {
    final formOk = _formKey.currentState!.validate();
    final choiceError = _groups.isEmpty
        ? 'Choose what you want to change'
        : _category == null
            ? 'Choose a reason'
            : null;
    setState(() => _choiceError = choiceError);
    if (!formOk || choiceError != null) return;
    Navigator.pop<EditAccessRequest>(context, (
      fields: [for (final g in _groups) ..._editableGroups[g]!],
      category: _category!,
      reason: _controller.text.trim(),
    ));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Request edit access',
              style: AppFont.style(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryDark,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'An admin must approve this. Once approved you can save one set of changes.',
              style: AppFont.style(fontSize: 12.5, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 14),
            Text('What do you want to change?', style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final g in _editableGroups.keys)
                FilterChip(
                  label: Text(g),
                  selected: _groups.contains(g),
                  onSelected: (v) => setState(() => v ? _groups.add(g) : _groups.remove(g)),
                ),
            ]),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: _category,
              decoration: const InputDecoration(labelText: 'Reason', border: OutlineInputBorder()),
              items: [for (final e in _reasonCategories.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _category = v),
            ),
            if (_choiceError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_choiceError!, style: AppFont.style(fontSize: 12, color: AppColors.danger)),
              ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _controller,
              maxLines: 3,
              maxLength: 300,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                hintText: 'What do you need to change, and why?',
                border: OutlineInputBorder(),
              ),
              validator: (v) =>
                  (v?.trim().length ?? 0) < 10 ? 'Please give a short reason (at least 10 characters)' : null,
            ),
            const SizedBox(height: 8),
            PrimaryPillButton(
              label: 'Send Request',
              onPressed: _send,
            ),
          ],
        ),
      ),
    );
  }
}
