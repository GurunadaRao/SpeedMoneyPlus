import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/auth_shell.dart';
import '../../../../core/widgets/pill_dropdown.dart';
import '../../../../core/widgets/pill_field.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../domain/indian_states.dart';
import '../../domain/onboarding_models.dart';
import '../onboarding_providers.dart';

class AddressStep extends ConsumerStatefulWidget {
  const AddressStep({super.key});

  @override
  ConsumerState<AddressStep> createState() => _AddressStepState();
}

class _AddressStepState extends ConsumerState<AddressStep> {
  static final _pinRe = RegExp(r'^[1-9][0-9]{5}$');

  final _line1 = TextEditingController();
  final _city = TextEditingController();
  final _pin = TextEditingController();
  final _line1Focus = FocusNode();
  final _cityFocus = FocusNode();
  final _pinFocus = FocusNode();
  String? _state;
  final _errors = <String, String>{};
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_line1, _city, _pin]) {
      c.dispose();
    }
    for (final f in [_line1Focus, _cityFocus, _pinFocus]) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final errors = <String, String>{
      if (_line1.text.trim().length < 5) 'line1': 'Enter your full address (min 5 characters)',
      if (_city.text.trim().length < 2) 'city': 'Required',
      if (_state == null) 'state': 'Required',
      if (!_pinRe.hasMatch(_pin.text.trim())) 'pin': 'Enter a valid 6-digit pincode',
    };
    setState(() => _errors..clear()..addAll(errors));
    if (errors.isNotEmpty || _busy) return;

    setState(() => _busy = true);
    try {
      await ref.read(onboardingProvider.notifier).submitAddress(AddressInput(
            line1: _line1.text.trim(),
            city: _city.text.trim(),
            state: _state!,
            pincode: _pin.text.trim(),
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
      fallbackIcon: LucideIcons.mapPin,
      title: 'Your Address',
      subtitle: 'Add your current residential address',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PillField(
            controller: _line1,
            focusNode: _line1Focus,
            icon: LucideIcons.house,
            hint: 'Address',
            errorText: _errors['line1'],
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            onSubmitted: (_) => _cityFocus.requestFocus(),
          ),
          const SizedBox(height: 16),
          PillField(
            controller: _city,
            focusNode: _cityFocus,
            icon: LucideIcons.building2,
            hint: 'City',
            errorText: _errors['city'],
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: 16),
          PillDropdown<String>(
            value: _state,
            hint: 'State',
            icon: LucideIcons.map,
            items: {for (final s in indianStates) s: s},
            errorText: _errors['state'],
            onChanged: (v) => setState(() {
              _state = v;
              _errors.remove('state');
            }),
          ),
          const SizedBox(height: 16),
          PillField(
            controller: _pin,
            focusNode: _pinFocus,
            icon: LucideIcons.mapPinned,
            hint: 'Pincode',
            errorText: _errors['pin'],
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 32),
          PrimaryPillButton(label: 'Continue', loading: _busy, onPressed: _submit),
        ],
      ),
    );
  }
}
