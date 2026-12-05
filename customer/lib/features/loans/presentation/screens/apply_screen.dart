import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../../profile/data/profile_repository.dart';
import '../../domain/loan_journey.dart';
import '../../domain/loan_models.dart';
import '../loan_providers.dart';
import '../widgets/loan_ui.dart';
import '../widgets/open_application_dialog.dart';

/// Apply in four short steps: choose the loan (with a live quote from the server), tell us about yourself, the
/// referrer (name + OTP-verified mobile, required), review.
class ApplyScreen extends ConsumerWidget {
  const ApplyScreen({super.key, required this.productId});
  final String productId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // One open application per customer: reached via a banner or link while one is open → explain instead of a form.
    final open = ref.watch(currentLoanProvider).asData?.value;
    if (open != null) return _AlreadyOpen(open);
    final product = ref.watch(loanProductProvider(productId));
    return product.when(
      data: (p) => p == null
          ? FlowScaffold(title: 'Product unavailable', children: [
              EmptyState(
                icon: LucideIcons.packageX,
                title: 'This loan is no longer offered',
                message: 'Choose another product to continue.',
                action: PrimaryPillButton(label: 'See loans', onPressed: () => context.go(AppRoutes.products)),
              ),
            ])
          : _ApplyFlow(product: p),
      loading: () => const Scaffold(backgroundColor: AppColors.background, body: Center(child: CircularProgressIndicator(color: AppColors.primary))),
      error: (e, _) => FlowScaffold(title: 'Apply', children: [
        AsyncBody<void>(value: AsyncError(e, StackTrace.empty), data: (_) => const SizedBox(), onRetry: () => ref.invalidate(loanProductsProvider)),
      ]),
    );
  }
}

class _AlreadyOpen extends StatelessWidget {
  const _AlreadyOpen(this.loan);
  final Loan loan;

  @override
  Widget build(BuildContext context) {
    final copy = openApplicationCopy(isActiveLoan: loan.status == LoanStatus.active, productTitle: loan.productTitle);
    return FlowScaffold(title: 'Apply', children: [
      EmptyState(
        icon: LucideIcons.fileClock,
        title: copy.title,
        message: copy.message,
        action: PrimaryPillButton(label: copy.goLabel, onPressed: () => context.go(AppRoutes.loan(loan.loanId))),
      ),
    ]);
  }
}

class _ApplyFlow extends ConsumerStatefulWidget {
  const _ApplyFlow({required this.product});
  final LoanProduct product;

  @override
  ConsumerState<_ApplyFlow> createState() => _ApplyFlowState();
}

class _ApplyFlowState extends ConsumerState<_ApplyFlow> {
  static const _titles = ['How much do you need?', 'About you', 'Who referred you?', 'Review and submit'];
  static const _subtitles = [
    'Pick an amount and a tenure. You’ll see exactly what you receive and repay.',
    'A few details for your application.',
    'Enter the name and mobile number of the person who referred you. We’ll send them a code to confirm.',
    'Check everything before you submit.',
  ];

  int _step = 0;

  // Step 1: the loan
  late int _amount = widget.product.defaultAmount;
  late TenureTier _tier = widget.product.tiers.first;
  late Frequency _frequency = widget.product.frequencies.first;
  LoanQuote? _quote;
  String? _quoteError;
  bool _quoting = false;
  int _quoteSeq = 0;
  Timer? _debounce;

  // Step 2: about you
  String? _employment;
  final _income = TextEditingController();
  final _employer = TextEditingController();
  final _workAddress = TextEditingController();
  final _nomineeName = TextEditingController();
  final _nomineePhone = TextEditingController();
  String? _relationship;
  Map<String, String> _errors = const {};

  // Step 3: referral (required)
  final _referralName = TextEditingController();
  final _referralPhone = TextEditingController();
  String? _referralId; // set once the referrer's number is verified
  String? _verifiedReferralPhone;
  String? _verifiedReferralName;

  // Step 4: submit
  bool _consent = false;
  bool _submitting = false;
  String? _idempotencyKey; // one per review screen, reused on retry

  @override
  void initState() {
    super.initState();
    _requestQuote(immediate: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final c in [_income, _employer, _workAddress, _nomineeName, _nomineePhone, _referralName, _referralPhone]) {
      c.dispose();
    }
    super.dispose();
  }

  void _requestQuote({bool immediate = false}) {
    _debounce?.cancel();
    setState(() => _quoting = true);
    _debounce = Timer(immediate ? Duration.zero : const Duration(milliseconds: 350), () async {
      final seq = ++_quoteSeq;
      try {
        final q = await ref.read(loanRepositoryProvider).quote(productId: widget.product.productId, principalPaise: _amount, tenureMonths: _tier.tenureMonths, frequency: _frequency);
        if (!mounted || seq != _quoteSeq) return;
        setState(() {
          _quote = q;
          _quoteError = null;
          _quoting = false;
        });
      } on ApiException catch (e) {
        if (!mounted || seq != _quoteSeq) return;
        setState(() {
          _quoteError = e.message;
          _quoting = false;
        });
      }
    });
  }

  void _setAmount(int paise) {
    final snapped = widget.product.snap(paise);
    if (snapped == _amount) return;
    setState(() => _amount = snapped);
    _requestQuote();
  }

  // ── Step 2 validation (UX only; the server validates again) ──
  Map<String, String> _validateDetails() {
    final e = <String, String>{};
    final myPhone = mobileKey(ref.read(profileProvider).asData?.value?.phone ?? '');
    if (_employment == null) e['employment'] = 'Choose how you earn.';
    final income = parseRupeesToPaise(_income.text);
    if (income == null || income <= 0) e['income'] = 'Enter your monthly income in rupees.';
    if (_employer.text.trim().length < 2) e['employer'] = 'Enter the name of your employer or business.';
    if (_workAddress.text.trim().length < 5) e['workAddress'] = 'Enter the address of your work or business.';
    if (!isValidPersonName(_nomineeName.text)) e['nomineeName'] = 'Enter the nominee’s full name.';
    if (!isValidMobile(_nomineePhone.text)) {
      e['nomineePhone'] = 'Enter a 10-digit mobile number.';
    } else if (mobileKey(_nomineePhone.text) == myPhone) {
      e['nomineePhone'] = 'The nominee needs a number different from yours.';
    } else if (_verifiedReferralPhone != null && mobileKey(_nomineePhone.text) == mobileKey(_verifiedReferralPhone!)) {
      e['nomineePhone'] = 'The nominee and the referrer need different numbers.';
    }
    if (_relationship == null) e['relationship'] = 'Choose your relationship with the nominee.';
    return e;
  }

  // ── Step 3 validation: a verified referrer (name + mobile) is required ──
  Map<String, String> _validateReferral() {
    final e = <String, String>{};
    if (_referralId == null) {
      if (!isValidPersonName(_referralName.text)) e['referralName'] = 'Enter the referrer’s full name.';
      e['referral'] = isValidMobile(_referralPhone.text) ? 'Tap Verify to confirm the referrer’s number.' : 'Enter the referrer’s 10-digit mobile number.';
    }
    return e;
  }

  Future<void> _verifyReferral() async {
    final phone = _referralPhone.text.trim();
    final name = _referralName.text.trim();
    if (!isValidPersonName(name)) return setState(() => _errors = {..._errors, 'referralName': 'Enter the referrer’s full name.'});
    if (!isValidMobile(phone)) return setState(() => _errors = {..._errors, 'referral': 'Enter a 10-digit mobile number.'});
    final myPhone = mobileKey(ref.read(profileProvider).asData?.value?.phone ?? '');
    if (mobileKey(phone) == myPhone || mobileKey(phone) == mobileKey(_nomineePhone.text)) {
      return setState(() => _errors = {..._errors, 'referral': 'Use a number that is not yours or your nominee’s.'});
    }
    final repo = ref.read(loanRepositoryProvider);
    try {
      final id = await repo.startReferral(phone, name: name);
      if (!mounted) return;
      final ok = await showOtpSheet(
        context,
        title: 'Verify your referrer',
        message: 'We sent a 6-digit code to +91 ${mobileKey(phone)}. Ask them to share it with you.',
        onVerify: (code) => repo.verifyReferral(id, code),
        onResend: () => repo.resendReferral(id),
      );
      if (!mounted || !ok) return;
      setState(() {
        _referralId = id;
        _verifiedReferralPhone = phone;
        _verifiedReferralName = name;
        _errors = Map.of(_errors)
          ..remove('referral')
          ..remove('referralName');
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _errors = {..._errors, 'referral': e.message});
    }
  }

  void _clearReferral() => setState(() {
        _referralPhone.clear();
        _referralId = null;
        _verifiedReferralPhone = null;
        _verifiedReferralName = null;
        _errors = Map.of(_errors)..remove('referral');
      });

  ApplicationDetails get _details => ApplicationDetails(
        employmentType: _employment!,
        monthlyIncomePaise: parseRupeesToPaise(_income.text)!,
        employerName: _employer.text.trim(),
        employerAddress: _workAddress.text.trim(),
        nominee: Nominee(name: _nomineeName.text.trim(), phone: _nomineePhone.text.trim(), relationship: _relationship!),
        referralId: _referralId,
      );

  void _next() {
    FocusScope.of(context).unfocus();
    if (_step == 0) {
      if (_quote == null || _quoteError != null || _quoting) return;
      return setState(() => _step = 1);
    }
    if (_step == 1) {
      final errors = _validateDetails();
      setState(() => _errors = errors);
      if (errors.isEmpty) setState(() => _step = 2);
      return;
    }
    if (_step == 2) {
      final errors = _validateReferral();
      setState(() => _errors = errors);
      if (errors.isNotEmpty) return;
      setState(() {
        _step = 3;
        _idempotencyKey = ApiClient.newIdempotencyKey();
        _consent = false;
      });
      return;
    }
    _submit();
  }

  void _back() {
    if (_step == 0) return context.canPop() ? context.pop() : context.go(AppRoutes.products);
    setState(() => _step--);
  }

  Future<void> _submit() async {
    if (!_consent || _submitting) return;
    setState(() => _submitting = true);
    try {
      final loan = await ref.read(loanRepositoryProvider).apply(
            productId: widget.product.productId,
            principalPaise: _amount,
            tenureMonths: _tier.tenureMonths,
            frequency: _frequency,
            details: _details,
            idempotencyKey: _idempotencyKey!,
          );
      refreshLoans(ref, loan.loanId);
      AppToast.success('Application submitted');
      if (mounted) context.go(AppRoutes.loan(loan.loanId));
    } on ApiException catch (e) {
      if (e.code == 'ACTIVE_LOAN_EXISTS') {
        // Another application was opened meanwhile (e.g. on another device): re-read and offer to go to it.
        refreshLoans(ref);
        final open = await ref.read(currentLoanProvider.future);
        if (open != null && mounted) {
          await showOpenApplicationDialog(context, loanId: open.loanId, productTitle: open.productTitle, isActiveLoan: open.status == LoanStatus.active);
          return;
        }
      }
      AppToast.error(e.message);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canContinue = switch (_step) {
      0 => _quote != null && _quoteError == null && !_quoting,
      1 || 2 => true,
      _ => _consent,
    };
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: FlowScaffold(
        title: _titles[_step],
        subtitle: _subtitles[_step],
        onBack: _back,
        trailing: Padding(padding: const EdgeInsets.only(right: 8), child: Center(child: Text('${_step + 1} of 4', style: LoanStyle.label))),
        bottom: Column(mainAxisSize: MainAxisSize.min, children: [
          if (_step == 0 && _quote != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(children: [
                Text('You receive', style: LoanStyle.label),
                const Spacer(),
                Text(formatPaise(_quote!.netDisbursalPaise), style: LoanStyle.figure(18, color: AppColors.primary)),
              ]),
            ),
          PrimaryPillButton(
            label: switch (_step) { 0 || 1 => 'Continue', 2 => 'Review', _ => 'Submit application' },
            loading: _submitting,
            onPressed: canContinue ? _next : null,
          ),
        ]),
        children: [
          _StepDots(step: _step),
          const SizedBox(height: 20),
          ...switch (_step) { 0 => _loanStep(), 1 => _aboutStep(), 2 => _referralStep(), _ => _reviewStep() },
        ],
      ),
    );
  }

  // ── Step 1 ──
  List<Widget> _loanStep() {
    final p = widget.product;
    return [
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Loan amount', style: LoanStyle.label),
          const SizedBox(height: 6),
          Text(formatPaise(_amount), style: LoanStyle.figure(36)),
          const SizedBox(height: 8),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              activeTrackColor: AppColors.primary,
              inactiveTrackColor: LoanStyle.line,
              thumbColor: AppColors.primary,
              overlayColor: AppColors.primary.withValues(alpha: 0.12),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 11),
            ),
            child: Slider(
              min: p.minAmountPaise.toDouble(),
              max: p.maxAmountPaise.toDouble(),
              divisions: p.stepCount > 0 && p.stepCount <= 400 ? p.stepCount : null,
              value: _amount.toDouble(),
              onChanged: p.stepCount == 0 ? null : (v) => _setAmount(v.round()),
            ),
          ),
          Row(children: [
            Text(formatPaiseShort(p.minAmountPaise), style: LoanStyle.label),
            const Spacer(),
            Text(formatPaiseShort(p.maxAmountPaise), style: LoanStyle.label),
          ]),
          if (p.amountChipsPaise.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final a in p.amountChipsPaise) _AmountChip(label: formatPaiseShort(a), selected: a == _amount, onTap: () => _setAmount(a)),
            ]),
          ],
        ]),
      ),
      const SectionLabel('Tenure'),
      for (final t in p.tiers) ...[
        ChoiceTile(
          selected: t.tenureMonths == _tier.tenureMonths,
          onTap: () {
            setState(() => _tier = t);
            _requestQuote(immediate: true);
          },
          title: '${t.tenureMonths} months',
          subtitle: '${formatBps(t.flatRateBps)} total interest',
        ),
        const SizedBox(height: 10),
      ],
      if (p.frequencies.length > 1) ...[
        const SectionLabel('Repay'),
        SegmentedButton<Frequency>(
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            selectedBackgroundColor: AppColors.primarySubtle,
            selectedForegroundColor: AppColors.primary,
            side: const BorderSide(color: LoanStyle.line),
            minimumSize: const Size.fromHeight(46),
          ),
          segments: [for (final f in p.frequencies) ButtonSegment(value: f, label: Text(f.label))],
          selected: {_frequency},
          onSelectionChanged: (s) {
            setState(() => _frequency = s.first);
            _requestQuote(immediate: true);
          },
        ),
      ],
      const SectionLabel('Your quote'),
      _QuotePanel(quote: _quote, error: _quoteError, loading: _quoting, frequency: _frequency),
    ];
  }

  // ── Step 2 ──
  List<Widget> _aboutStep() => [
        Text('How do you earn?', style: LoanStyle.heading),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in employmentTypes.entries) _AmountChip(label: e.value, selected: _employment == e.key, onTap: () => setState(() => _employment = e.key)),
        ]),
        if (_errors['employment'] != null) _FieldError(_errors['employment']!),
        const SizedBox(height: 20),
        LoanField(
          label: 'Monthly income',
          controller: _income,
          prefixText: '₹ ',
          hint: '35,000',
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(9)],
          error: _errors['income'],
        ),
        LoanField(label: _employment == 'salaried' ? 'Employer name' : 'Business or farm name', controller: _employer, textCapitalization: TextCapitalization.words, error: _errors['employer']),
        LoanField(label: 'Work address', controller: _workAddress, maxLines: 2, textCapitalization: TextCapitalization.sentences, error: _errors['workAddress']),
        const SectionLabel('Nominee'),
        LoanField(label: 'Full name', controller: _nomineeName, textCapitalization: TextCapitalization.words, error: _errors['nomineeName']),
        LoanField(
          label: 'Mobile number',
          controller: _nomineePhone,
          prefixText: '+91 ',
          keyboardType: TextInputType.phone,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
          error: _errors['nomineePhone'],
        ),
        Text('Relationship', style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textSecondary)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final r in relationships.entries) _AmountChip(label: r.value, selected: _relationship == r.key, onTap: () => setState(() => _relationship = r.key)),
        ]),
        if (_errors['relationship'] != null) _FieldError(_errors['relationship']!),
      ];

  // ── Step 3: referral (required) ──
  List<Widget> _referralStep() => [
        if (_referralId != null)
          Panel(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(children: [
              const Icon(LucideIcons.badgeCheck, color: AppColors.primary, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_verifiedReferralName!, style: LoanStyle.value),
                  Text('+91 ${mobileKey(_verifiedReferralPhone!)} · verified', style: LoanStyle.label),
                ]),
              ),
              TextButton(onPressed: _clearReferral, child: const Text('Change')),
            ]),
          )
        else ...[
          LoanField(
            label: 'Referrer’s full name',
            controller: _referralName,
            textCapitalization: TextCapitalization.words,
            error: _errors['referralName'],
            onChanged: (_) => setState(() => _errors = Map.of(_errors)..remove('referralName')),
          ),
          LoanField(
            label: 'Referrer’s mobile number',
            controller: _referralPhone,
            prefixText: '+91 ',
            helper: 'We’ll send them a code to confirm they referred you.',
            keyboardType: TextInputType.phone,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(10)],
            error: _errors['referral'],
            onChanged: (_) => setState(() {}),
            suffix: _referralPhone.text.length == 10 ? TextButton(onPressed: _verifyReferral, child: const Text('Verify')) : null,
          ),
        ],
      ];

  // ── Step 4 ──
  List<Widget> _reviewStep() {
    final q = _quote!;
    final d = _details;
    return [
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.product.title, style: LoanStyle.label),
          const SizedBox(height: 6),
          Text(formatPaise(q.principalPaise), style: LoanStyle.figure(30)),
          const SizedBox(height: 4),
          Text('${_tier.tenureMonths} months · ${_frequency.label.toLowerCase()} repayments', style: LoanStyle.body),
          const HairlineDivider(),
          InfoRow('You receive', formatPaise(q.netDisbursalPaise), emphasize: true, valueColor: AppColors.primary),
          InfoRow('${q.instalments.length} instalments of', formatPaise(q.instalmentPaise)),
          InfoRow('Total to repay', formatPaise(q.totalPayablePaise)),
        ]),
      ),
      const SectionLabel('Your details'),
      Panel(
        child: Column(children: [
          InfoRow('Work', employmentTypes[d.employmentType]!),
          InfoRow('Monthly income', formatPaise(d.monthlyIncomePaise)),
          InfoRow(d.employmentType == 'salaried' ? 'Employer' : 'Business', d.employerName),
          const HairlineDivider(),
          InfoRow('Nominee', '${d.nominee.name} · ${relationships[d.nominee.relationship]}'),
          InfoRow('Nominee mobile', '+91 ${mobileKey(d.nominee.phone)}'),
          if (_verifiedReferralPhone != null) InfoRow('Referrer', '${_verifiedReferralName ?? ''} · +91 ${mobileKey(_verifiedReferralPhone!)}'),
        ]),
      ),
      const SizedBox(height: 16),
      Notice(
        icon: LucideIcons.fileText,
        title: 'What happens next',
        message: 'You’ll upload your Aadhaar, PAN, a selfie and your signature. Once approved, you add your bank account and sign the sanction letter.',
      ),
      const SizedBox(height: 12),
      InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _consent = !_consent),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Checkbox(value: _consent, onChanged: (v) => setState(() => _consent = v ?? false), activeColor: AppColors.primary),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('I confirm these details are correct and agree to SpeedMoney checking them.', style: LoanStyle.body),
              ),
            ),
          ]),
        ),
      ),
    ];
  }
}

class _StepDots extends StatelessWidget {
  const _StepDots({required this.step});
  final int step;

  @override
  Widget build(BuildContext context) => Row(children: [
        for (var i = 0; i < 4; i++) ...[
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              height: 4,
              decoration: BoxDecoration(color: i <= step ? AppColors.primary : LoanStyle.line, borderRadius: BorderRadius.circular(99)),
            ),
          ),
          if (i < 3) const SizedBox(width: 6),
        ],
      ]);
}

class _AmountChip extends StatelessWidget {
  const _AmountChip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? AppColors.primary : AppColors.surface,
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: selected ? AppColors.primary : LoanStyle.line),
            ),
            child: Text(label, style: AppFont.style(fontSize: 14, fontWeight: FontWeight.w600, color: selected ? Colors.white : AppColors.textPrimary)),
          ),
        ),
      );
}

class _FieldError extends StatelessWidget {
  const _FieldError(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 8, left: 4), child: Text(text, style: AppFont.style(fontSize: 12, color: AppColors.error)));
}

/// The live price breakdown.
class _QuotePanel extends StatelessWidget {
  const _QuotePanel({required this.quote, required this.error, required this.loading, required this.frequency});
  final LoanQuote? quote;
  final String? error;
  final bool loading;
  final Frequency frequency;

  @override
  Widget build(BuildContext context) {
    if (error != null) return Notice(title: 'We can’t offer this combination', message: error, tone: Tone.warning, icon: LucideIcons.triangleAlert);
    final q = quote;
    if (q == null) return const Panel(child: SizedBox(height: 120, child: Center(child: CircularProgressIndicator(color: AppColors.primary, strokeWidth: 2.5))));
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: loading ? 0.45 : 1,
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Repay every ${frequency.period}', style: LoanStyle.label),
                const SizedBox(height: 4),
                Text(formatPaise(q.instalmentPaise), style: LoanStyle.figure(26)),
              ]),
            ),
            StatusBadge('${q.instalments.length} instalments', tone: Tone.neutral),
          ]),
          const HairlineDivider(),
          InfoRow('Loan amount', formatPaise(q.principalPaise)),
          InfoRow('Interest', formatPaise(q.interestPaise)),
          for (final c in q.charges) InfoRow(c.label, '− ${formatPaise(c.amountPaise)}'),
          const HairlineDivider(),
          InfoRow('You receive', formatPaise(q.netDisbursalPaise), emphasize: true, valueColor: AppColors.primary),
          InfoRow('Total to repay', formatPaise(q.totalPayablePaise), emphasize: true),
          const SizedBox(height: 6),
          Text('Annual percentage rate (APR) ${q.aprPercent.toStringAsFixed(1)}%. Charges are deducted from the amount you receive.', style: LoanStyle.label.copyWith(fontSize: 12)),
        ]),
      ),
    );
  }
}
