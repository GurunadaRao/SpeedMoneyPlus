import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/auth_shell.dart';
import '../../../../core/widgets/pill_dropdown.dart';
import '../../../../core/widgets/pill_field.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../domain/onboarding_models.dart';
import '../onboarding_providers.dart';

/// Name, date of birth and gender (the server's `profile` step). The source split gender into the
/// address screen; the server takes all four together, so they are collected together here.
class DetailsStep extends ConsumerStatefulWidget {
  const DetailsStep({super.key});

  @override
  ConsumerState<DetailsStep> createState() => _DetailsStepState();
}

class _DetailsStepState extends ConsumerState<DetailsStep> {
  static final _nameRe = RegExp(r"^\p{L}[\p{L} .'-]*$", unicode: true);
  static const _genders = {'male': 'Male', 'female': 'Female', 'other': 'Others'};

  final _first = TextEditingController();
  final _last = TextEditingController();
  final _dobText = TextEditingController();
  final _firstFocus = FocusNode();
  final _lastFocus = FocusNode();
  final _dobFocus = FocusNode();
  DateTime? _dob;
  String? _gender;
  final _errors = <String, String>{};
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_first, _last, _dobText]) {
      c.dispose();
    }
    for (final f in [_firstFocus, _lastFocus, _dobFocus]) {
      f.dispose();
    }
    super.dispose();
  }

  String? _nameError(String v, {int min = 1}) {
    final s = v.trim();
    if (s.isEmpty) return 'Required';
    if (s.length < min) return 'At least $min characters';
    if (!_nameRe.hasMatch(s)) return 'Use letters only';
    return null;
  }

  Future<void> _pickDob() async {
    // Only ages 21–80 can be picked (the server enforces the same rule).
    final now = DateTime.now();
    final latest = DateTime(now.year - 21, now.month, now.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: _dob ?? latest,
      firstDate: DateTime(now.year - 81, now.month, now.day + 1),
      lastDate: latest,
      helpText: 'Date of birth (21 or older)',
    );
    if (picked == null) return;
    setState(() {
      _dob = picked;
      _dobText.text = DateFormat('dd/MM/yyyy').format(picked);
      _errors.remove('dob');
    });
  }

  Future<void> _submit() async {
    final errors = <String, String>{
      'first': ?_nameError(_first.text, min: 2),
      'last': ?_nameError(_last.text),
      if (_dob == null) 'dob': 'Select your date of birth (21+)',
      if (_gender == null) 'gender': 'Required',
    };
    setState(() => _errors..clear()..addAll(errors));
    if (errors.isNotEmpty || _busy) return;

    setState(() => _busy = true);
    try {
      await ref.read(onboardingProvider.notifier).submitProfile(ProfileInput(
            firstName: _first.text.trim(),
            lastName: _last.text.trim(),
            dob: DateFormat('yyyy-MM-dd').format(_dob!),
            gender: _gender!,
          ));
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.error(e.message);
      if (e.code == 'ONBOARDING_OUT_OF_ORDER') ref.read(onboardingProvider.notifier).refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StepScaffold(
      illustration: 'assets/images/illustrations/register_identity.png',
      fallbackIcon: LucideIcons.userRound,
      title: 'Your Details',
      subtitle: 'Enter your name, date of birth and gender',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PillField(
            controller: _first,
            focusNode: _firstFocus,
            icon: LucideIcons.user,
            hint: 'First name',
            errorText: _errors['first'],
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            onSubmitted: (_) => _lastFocus.requestFocus(),
          ),
          const SizedBox(height: 16),
          PillField(
            controller: _last,
            focusNode: _lastFocus,
            icon: LucideIcons.user,
            hint: 'Last name',
            errorText: _errors['last'],
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          PillField(
            controller: _dobText,
            focusNode: _dobFocus,
            icon: LucideIcons.calendar,
            hint: 'Date of birth (DD/MM/YYYY)',
            errorText: _errors['dob'],
            readOnly: true,
            onTap: _pickDob,
          ),
          const SizedBox(height: 16),
          PillDropdown<String>(
            value: _gender,
            hint: 'Gender',
            icon: LucideIcons.users,
            items: _genders,
            errorText: _errors['gender'],
            onChanged: (v) => setState(() {
              _gender = v;
              _errors.remove('gender');
            }),
          ),
          const SizedBox(height: 32),
          PrimaryPillButton(label: 'Continue', loading: _busy, onPressed: _submit),
        ],
      ),
    );
  }
}
