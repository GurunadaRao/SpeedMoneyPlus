import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/widgets/app_toast.dart';
import '../../../../core/widgets/primary_pill_button.dart';
import '../../domain/loan_journey.dart';
import '../../domain/loan_models.dart';
import '../../domain/loan_repository.dart';
import '../../../inbox/presentation/inbox_providers.dart';
import '../../../inbox/presentation/screens/inbox_screens.dart' show openLoanDocument;
import '../capture/photo_cropper.dart';
import '../capture/selfie_check.dart';
import '../loan_providers.dart';
import '../widgets/loan_ui.dart';
import '../widgets/sanction_letter_view.dart';

const _maxUploadBytes = 5 * 1024 * 1024;

/// Loads the loan, then builds the step. Keeps every step screen free of loading/error plumbing.
class _WithLoan extends ConsumerWidget {
  const _WithLoan({required this.loanId, required this.title, required this.builder});
  final String loanId;
  final String title;
  final Widget Function(Loan loan) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loan = ref.watch(loanProvider(loanId));
    return loan.hasValue
        ? builder(loan.requireValue)
        : FlowScaffold(title: title, children: [AsyncBody<Loan>(value: loan, data: (_) => const SizedBox(), onRetry: () => ref.invalidate(loanProvider(loanId)))]);
  }
}

// ════════════════════════════ Documents (KYC) ════════════════════════════

class KycScreen extends StatelessWidget {
  const KycScreen({super.key, required this.loanId});
  final String loanId;

  @override
  Widget build(BuildContext context) => _WithLoan(loanId: loanId, title: 'Your documents', builder: (l) => _KycForm(loan: l));
}

class _KycForm extends ConsumerStatefulWidget {
  const _KycForm({required this.loan});
  final Loan loan;

  @override
  ConsumerState<_KycForm> createState() => _KycFormState();
}

class _KycFormState extends ConsumerState<_KycForm> {
  final _aadhaar = TextEditingController();
  final _pan = TextEditingController();
  final _refs = <DocKind, String>{};
  final _names = <DocKind, String>{};
  final _uploading = <DocKind>{};
  Map<String, String> _errors = const {};
  bool _submitting = false;
  late final String _key = ApiClient.newIdempotencyKey();

  List<DocKind> get _kinds => [DocKind.aadhaar, DocKind.pan, DocKind.selfie, DocKind.signature, if (widget.loan.assetDocRequired) DocKind.asset];

  @override
  void dispose() {
    _aadhaar.dispose();
    _pan.dispose();
    super.dispose();
  }

  Future<void> _pick(DocKind kind) async {
    final file = await pickDocument(context, ref, kind);
    if (file == null || !mounted) return;
    setState(() => _uploading.add(kind));
    try {
      final ref_ = await ref.read(loanRepositoryProvider).uploadDocument(widget.loan.loanId, kind, file);
      if (!mounted) return;
      setState(() {
        _refs[kind] = ref_;
        _names[kind] = file.name;
      });
    } on ApiException catch (e) {
      AppToast.error(e.message);
    } finally {
      if (mounted) setState(() => _uploading.remove(kind));
    }
  }

  Future<void> _submit() async {
    final errors = <String, String>{
      if (!isValidAadhaar(_aadhaar.text)) 'aadhaar': 'Enter your 12-digit Aadhaar number.',
      if (!isValidPan(_pan.text)) 'pan': 'Enter your 10-character PAN, like ABCDE1234F.',
    };
    setState(() => _errors = errors);
    if (errors.isNotEmpty || _kinds.any((k) => !_refs.containsKey(k))) return;
    setState(() => _submitting = true);
    try {
      await ref.read(loanRepositoryProvider).submitKyc(
            widget.loan.loanId,
            aadhaarNumber: digitsOnly(_aadhaar.text),
            panNumber: _pan.text.trim().toUpperCase(),
            fileRefs: Map.of(_refs),
            idempotencyKey: _key,
          );
      refreshLoans(ref, widget.loan.loanId);
      AppToast.success('Documents submitted');
      if (mounted) context.go(AppRoutes.loan(widget.loan.loanId));
    } on ApiException catch (e) {
      AppToast.error(e.message);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _kinds.every(_refs.containsKey) && _uploading.isEmpty;
    return FlowScaffold(
      title: 'Your documents',
      subtitle: 'We use these to confirm it’s you. They are stored securely and only seen by our verification team.',
      bottom: PrimaryPillButton(label: 'Submit documents', loading: _submitting, onPressed: ready ? _submit : null),
      children: [
        LoanField(
          label: 'Aadhaar number',
          controller: _aadhaar,
          hint: '1234 5678 9012',
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(12)],
          error: _errors['aadhaar'],
        ),
        LoanField(
          label: 'PAN',
          controller: _pan,
          hint: 'ABCDE1234F',
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')), const UpperCaseFormatter(), LengthLimitingTextInputFormatter(10)],
          error: _errors['pan'],
        ),
        const SectionLabel('Uploads'),
        for (final k in _kinds) ...[
          DocumentTile(kind: k, fileName: _names[k], uploading: _uploading.contains(k), onTap: _uploading.contains(k) ? null : () => _pick(k)),
          const SizedBox(height: 10),
        ],
        const SizedBox(height: 6),
        Text('JPG or PNG, up to 5 MB. Aadhaar, PAN and asset documents can also be PDFs.', style: LoanStyle.label.copyWith(fontSize: 12)),
      ],
    );
  }
}

/// One document to upload: what it is, and whether it's done.
class DocumentTile extends StatelessWidget {
  const DocumentTile({super.key, required this.kind, required this.fileName, required this.uploading, required this.onTap});
  final DocKind kind;
  final String? fileName;
  final bool uploading;
  final VoidCallback? onTap;

  IconData get _icon => switch (kind) {
        DocKind.selfie => LucideIcons.scanFace,
        DocKind.signature => LucideIcons.signature,
        DocKind.asset => LucideIcons.house,
        _ => LucideIcons.idCard,
      };

  @override
  Widget build(BuildContext context) {
    final done = fileName != null;
    return Panel(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      borderColor: done ? AppColors.primaryContainer : LoanStyle.line,
      child: Row(children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(color: done ? AppColors.primarySubtle : AppColors.surfaceContainerLow, borderRadius: BorderRadius.circular(12)),
          child: Icon(done ? LucideIcons.check : _icon, size: 20, color: done ? AppColors.primary : AppColors.textSecondary),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(kind.label, style: LoanStyle.value.copyWith(fontSize: 15)),
            const SizedBox(height: 2),
            Text(done ? fileName! : kind.hint, maxLines: 1, overflow: TextOverflow.ellipsis, style: LoanStyle.label),
          ]),
        ),
        const SizedBox(width: 8),
        if (uploading)
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary))
        else
          Text(done ? 'Replace' : 'Add', style: AppFont.style(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.primary)),
      ]),
    );
  }
}

/// Gets [kind] from the customer, checking type and size before anything is uploaded: a selfie comes from the
/// face-checked front camera; a photo of any other document is cropped (a signature to a strict 3:1 strip);
/// a PDF goes as it is.
Future<PickedDocument?> pickDocument(BuildContext context, WidgetRef ref, DocKind kind) async {
  final source = kind == DocKind.selfie ? 'selfie' : await _chooseSource(context, kind);
  if (source == null || !context.mounted) return null;
  try {
    final doc = await switch (source) {
      'selfie' => ref.read(selfieCaptureProvider).capture(context).then((bytes) => _jpeg(kind, bytes)),
      'pdf' => _pickPdf(),
      _ => _pickAndCropPhoto(context, ref, kind, source == 'camera' ? ImageSource.camera : ImageSource.gallery),
    };
    if (doc == null) return null;
    if (doc.bytes.length > _maxUploadBytes) {
      AppToast.error('That file is over 5 MB. Please choose a smaller one.');
      return null;
    }
    return doc;
  } catch (_) {
    AppToast.error('We couldn’t open that file. Please try another.');
    return null;
  }
}

PickedDocument? _jpeg(DocKind kind, Uint8List? bytes) => bytes == null ? null : PickedDocument(bytes: bytes, mime: 'image/jpeg', name: '${kind.wire}.jpg');

Future<PickedDocument?> _pickPdf() async {
  final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf']);
  if (files.isEmpty) return null;
  return PickedDocument(bytes: await files.first.readAsBytes(), mime: 'application/pdf', name: files.first.name);
}

Future<PickedDocument?> _pickAndCropPhoto(BuildContext context, WidgetRef ref, DocKind kind, ImageSource source) async {
  final photo = await ref.read(imagePickerProvider).pickImage(source: source, maxWidth: 2000, imageQuality: 85);
  if (photo == null || !context.mounted) return null;
  return _jpeg(kind, await ref.read(photoCropperProvider).crop(context, photo.path, CropSpec.forKind(kind)));
}

Future<String?> _chooseSource(BuildContext context, DocKind kind) => showModalBottomSheet<String>(
    context: context,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(left: 8, bottom: 8), child: Text(kind.label, style: LoanStyle.heading.copyWith(fontSize: 18))),
          if (!kIsWeb) _SheetOption(icon: LucideIcons.camera, label: 'Take a photo', onTap: () => Navigator.pop(ctx, 'camera')),
          _SheetOption(icon: LucideIcons.image, label: 'Choose from gallery', onTap: () => Navigator.pop(ctx, 'gallery')),
          if (kind.allowPdf) _SheetOption(icon: LucideIcons.fileText, label: 'Choose a PDF', onTap: () => Navigator.pop(ctx, 'pdf')),
        ]),
      ),
    ),
  );

class _SheetOption extends StatelessWidget {
  const _SheetOption({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        leading: Icon(icon, color: AppColors.primary, size: 22),
        title: Text(label, style: LoanStyle.value.copyWith(fontSize: 15)),
        onTap: onTap,
      );
}

// ════════════════════════════ Bank account ════════════════════════════

class BankScreen extends StatelessWidget {
  const BankScreen({super.key, required this.loanId});
  final String loanId;

  @override
  Widget build(BuildContext context) => _WithLoan(loanId: loanId, title: 'Bank account', builder: (l) => _BankForm(loan: l));
}

class _BankForm extends ConsumerStatefulWidget {
  const _BankForm({required this.loan});
  final Loan loan;

  @override
  ConsumerState<_BankForm> createState() => _BankFormState();
}

class _BankFormState extends ConsumerState<_BankForm> {
  final _holder = TextEditingController();
  final _account = TextEditingController();
  final _confirm = TextEditingController();
  final _ifsc = TextEditingController();
  Map<String, String> _errors = const {};
  bool _submitting = false;
  late final String _key = ApiClient.newIdempotencyKey();

  @override
  void dispose() {
    for (final c in [_holder, _account, _confirm, _ifsc]) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, String> bankErrors() => {
        if (!isValidPersonName(_holder.text)) 'holder': 'Enter the name exactly as it appears on the account.',
        if (!isValidAccountNumber(_account.text)) 'account': 'Account numbers are 9 to 18 digits.',
        if (_confirm.text.trim() != _account.text.trim()) 'confirm': 'The account numbers don’t match.',
        if (!isValidIfsc(_ifsc.text)) 'ifsc': 'Enter the 11-character IFSC, like SBIN0001234.',
      };

  Future<void> _submit() async {
    final errors = bankErrors();
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;
    final ok = await confirmSheet(
      context,
      title: 'Send money to this account?',
      message: '${_holder.text.trim()}\nA/c ending ${_account.text.trim().substring(_account.text.trim().length - 4)} · ${_ifsc.text.trim().toUpperCase()}',
      confirmLabel: 'Yes, use this account',
    );
    if (!ok || !mounted) return;
    setState(() => _submitting = true);
    try {
      await ref.read(loanRepositoryProvider).submitBank(
            widget.loan.loanId,
            holderName: _holder.text.trim(),
            accountNumber: _account.text.trim(),
            ifsc: _ifsc.text.trim().toUpperCase(),
            idempotencyKey: _key,
          );
      refreshLoans(ref, widget.loan.loanId);
      AppToast.success('Bank account added');
      if (mounted) context.go(AppRoutes.loan(widget.loan.loanId));
    } on ApiException catch (e) {
      AppToast.error(e.message);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) => FlowScaffold(
        title: 'Where should we send the money?',
        subtitle: 'Use a savings or current account in your own name. We’ll verify it before payout.',
        bottom: PrimaryPillButton(label: 'Continue', loading: _submitting, onPressed: _submit),
        children: [
          Panel(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(children: [
              Text('Payout', style: LoanStyle.label),
              const Spacer(),
              Text(formatPaise(widget.loan.quote.netDisbursalPaise), style: LoanStyle.figure(18, color: AppColors.primary)),
            ]),
          ),
          const SizedBox(height: 20),
          LoanField(label: 'Account holder name', controller: _holder, textCapitalization: TextCapitalization.words, error: _errors['holder']),
          LoanField(
            label: 'Account number',
            controller: _account,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(18)],
            error: _errors['account'],
          ),
          LoanField(
            label: 'Confirm account number',
            controller: _confirm,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(18)],
            error: _errors['confirm'],
          ),
          LoanField(
            label: 'IFSC',
            controller: _ifsc,
            hint: 'SBIN0001234',
            helper: 'Printed on your cheque book or passbook.',
            textCapitalization: TextCapitalization.characters,
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')), LengthLimitingTextInputFormatter(11)],
            error: _errors['ifsc'],
          ),
        ],
      );
}

// ════════════════════════════ Sanction letter (KFS + sanction letter, e-sign) ════════════════════════════

class AgreementScreen extends ConsumerStatefulWidget {
  const AgreementScreen({super.key, required this.loanId, this.today});
  final String loanId;

  /// Test seam; defaults to now.
  final DateTime? today;

  @override
  ConsumerState<AgreementScreen> createState() => _AgreementScreenState();
}

class _AgreementScreenState extends ConsumerState<AgreementScreen> {
  bool _accepted = false;
  bool _starting = false;
  bool _choosing = false;

  /// The EMI start is part of the agreement: changing it changes what is signed, so the key facts are re-read.
  Future<void> _chooseStart(EmiStart start) async {
    if (_choosing) return;
    setState(() => _choosing = true);
    try {
      await ref.read(loanRepositoryProvider).chooseEmiStart(widget.loanId, start);
      ref.invalidate(keyFactsProvider(widget.loanId));
    } on ApiException catch (e) {
      AppToast.error(e.message);
    } finally {
      if (mounted) setState(() => _choosing = false);
    }
  }

  bool _canChoose(KeyFacts k) => k.canStartThisMonth(widget.today ?? DateTime.now());

  Future<void> _sign(KeyFacts kfs) async {
    final repo = ref.read(loanRepositoryProvider);
    setState(() => _starting = true);
    String proofId;
    try {
      // EMI day already passed this month → no choice was shown; record "next month" so the customer signs exactly that.
      if (kfs.emiDays.isNotEmpty && !_canChoose(kfs) && kfs.emiStart != EmiStart.nextMonth) {
        kfs = await repo.chooseEmiStart(widget.loanId, EmiStart.nextMonth);
        ref.invalidate(keyFactsProvider(widget.loanId));
      }
      proofId = await repo.startEsign(widget.loanId, kfs.kfsHash);
    } on ApiException catch (e) {
      AppToast.error(e.message);
      if (e.code == 'KFS_CHANGED') ref.invalidate(keyFactsProvider(widget.loanId));
      return;
    } finally {
      if (mounted) setState(() => _starting = false);
    }
    if (!mounted) return;
    final ok = await showOtpSheet(
      context,
      title: 'Sign with OTP',
      message: 'Enter the 6-digit code sent to your registered mobile number to sign the sanction letter.',
      verifyLabel: 'Sign sanction letter',
      onVerify: (code) => repo.verifyEsign(widget.loanId, kfsHash: kfs.kfsHash, proofId: proofId, otp: code),
      onResend: () async => proofId = await repo.startEsign(widget.loanId, kfs.kfsHash),
    );
    if (!ok || !mounted) return;
    refreshLoans(ref, widget.loanId);
    AppToast.success('Sanction letter signed');
    context.go(AppRoutes.loan(widget.loanId));
  }

  @override
  Widget build(BuildContext context) {
    final kfs = ref.watch(keyFactsProvider(widget.loanId));
    final k = kfs.asData?.value;
    final choose = k != null && _canChoose(k);
    final needsChoice = k != null && choose && k.needsEmiStart;
    return FlowScaffold(
      title: 'Your sanction letter',
      subtitle: 'The Key Facts Statement and Sanction Letter below are what you sign with OTP. Please read them fully before signing.',
      bottom: k == null || k.signed
          ? null
          : Column(mainAxisSize: MainAxisSize.min, children: [
              InkWell(
                onTap: () => setState(() => _accepted = !_accepted),
                child: Row(children: [
                  Checkbox(value: _accepted, onChanged: (v) => setState(() => _accepted = v ?? false), activeColor: AppColors.primary),
                  Expanded(child: Text(acceptLine, style: LoanStyle.body)),
                ]),
              ),
              const SizedBox(height: 8),
              if (needsChoice)
                Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Choose when your EMIs start to continue.', style: LoanStyle.body)),
              PrimaryPillButton(label: 'Sign with OTP', loading: _starting, onPressed: _accepted && !needsChoice && !_choosing ? () => _sign(k) : null),
            ]),
      children: [
        if (k?.signed ?? false) ...[_SignedAgreementPdf(loanId: widget.loanId), const SizedBox(height: 16)],
        if (k != null && !k.signed && k.emiDays.isNotEmpty) ...[
          if (choose)
            EmiStartPicker(days: k.emiDays, selected: k.emiStart, busy: _choosing, onPick: _chooseStart)
          else
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Your EMI dates', style: LoanStyle.heading),
                const SizedBox(height: 4),
                Text('Your EMIs are due on ${emiDaysText(k.emiDays)}, starting next month.', style: LoanStyle.body),
              ]),
            ),
          const SizedBox(height: 16),
        ],
        AsyncBody<KeyFacts>(
          value: kfs,
          onRetry: () => ref.invalidate(keyFactsProvider(widget.loanId)),
          data: (k) => k.sanction.isEmpty
              ? KeyFactsView(kfs: k) // older server: the short key facts
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (k.signed) ...[
                    const Notice(title: 'Signed', message: 'You signed this sanction letter. A copy is kept with your loan.', tone: Tone.positive, icon: LucideIcons.badgeCheck),
                    const SizedBox(height: 16),
                  ],
                  SanctionLetterView(blocks: k.sanction),
                ]),
        ),
      ],
    );
  }
}

/// "When should your EMIs start?" — this month (if the EMI day is still ahead when the money arrives) or next month.
class EmiStartPicker extends StatelessWidget {
  const EmiStartPicker({super.key, required this.days, required this.selected, required this.busy, required this.onPick});

  final List<int> days;
  final EmiStart? selected;
  final bool busy;
  final ValueChanged<EmiStart> onPick;

  @override
  Widget build(BuildContext context) {
    final sorted = [...days]..sort();
    final first = ordinalDay(sorted.first);
    final dates = emiDaysText(days);
    final thisMonth = sorted.length == 1
        ? 'First EMI on the $first of the month your money arrives. If it arrives on or after the $first, your EMIs start the next month.'
        : 'First EMI on the next of these dates after your money arrives, in the same month. If both have passed, it is the $first of the next month.';
    final nextMonth = 'First EMI on the $first of the month after your money arrives.';
    Widget option(EmiStart value, String title, String text) {
      final on = selected == value;
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: busy ? null : () => onPick(value),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: on ? AppColors.primary.withValues(alpha: 0.06) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: on ? AppColors.primary : LoanStyle.line, width: on ? 1.6 : 1),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(on ? LucideIcons.circleCheck : LucideIcons.circle, size: 20, color: on ? AppColors.primary : AppColors.textMuted),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: LoanStyle.heading),
                  const SizedBox(height: 2),
                  Text(text, style: LoanStyle.body),
                ]),
              ),
            ]),
          ),
        ),
      );
    }

    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('When should your EMIs start?', style: LoanStyle.heading),
        const SizedBox(height: 4),
        Text('Your EMIs are due on $dates.', style: LoanStyle.body),
        option(EmiStart.thisMonth, 'This month', thisMonth),
        option(EmiStart.nextMonth, 'Next month', nextMonth),
        if (busy) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator(minHeight: 2)),
      ]),
    );
  }
}

/// The acceptance line of the sanction letter template; ticking it is what the OTP then signs.
const acceptLine = 'I have read and understood the Key Fact Statement and Sanction Letter issued by the Lender with respect to my loan application and accept the same.';

/// The signed sanction letter itself (the PDF the server generates after e-sign). Loans signed before the sanction
/// letter have a "Loan Agreement" PDF instead.
class _SignedAgreementPdf extends ConsumerWidget {
  const _SignedAgreementPdf({required this.loanId});
  final String loanId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final docs = ref.watch(loanDocumentsProvider(loanId));
    final agreement = docs.asData?.value.where((d) => const {'sanction_letter', 'agreement'}.contains(d.type)).firstOrNull;
    final ready = agreement?.canOpen ?? false;
    return Panel(
      child: Row(children: [
        const Icon(LucideIcons.fileSignature, color: AppColors.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Signed sanction letter (PDF)', style: LoanStyle.heading),
            const SizedBox(height: 2),
            Text(
              docs.hasError
                  ? 'Could not load. Tap refresh to try again.'
                  : ready
                      ? [if (agreement!.serial != null) agreement.serial!, 'Tap Open to view'].join(' · ')
                      : 'Being prepared — this takes a few seconds.',
              style: LoanStyle.body,
            ),
          ]),
        ),
        if (ready)
          TextButton(onPressed: () => openLoanDocument(ref, agreement!), child: const Text('Open'))
        else
          IconButton(tooltip: 'Refresh', icon: const Icon(LucideIcons.refreshCw, size: 18), onPressed: () => ref.invalidate(loanDocumentsProvider(loanId))),
      ]),
    );
  }
}

class KeyFactsView extends StatelessWidget {
  const KeyFactsView({super.key, required this.kfs});
  final KeyFacts kfs;

  @override
  Widget build(BuildContext context) {
    final q = kfs.quote;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (kfs.signed) ...[
        const Notice(title: 'Signed', message: 'You signed this agreement. A copy is kept with your loan.', tone: Tone.positive, icon: LucideIcons.badgeCheck),
        const SizedBox(height: 16),
      ],
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(kfs.productTitle, style: LoanStyle.label),
          const SizedBox(height: 6),
          Text(formatPaise(q.principalPaise), style: LoanStyle.figure(30)),
          const SizedBox(height: 4),
          Text('Borrower: ${kfs.borrowerName}', style: LoanStyle.body),
          const HairlineDivider(),
          InfoRow('Tenure', '${kfs.tenureMonths} months'),
          InfoRow('Repayment', kfs.frequency.label),
          InfoRow('Total interest (flat)', formatBps(kfs.flatRateBps)),
          InfoRow('APR', '${q.aprPercent.toStringAsFixed(1)}%'),
        ]),
      ),
      const SectionLabel('Money'),
      Panel(
        child: Column(children: [
          InfoRow('Loan amount', formatPaise(q.principalPaise)),
          for (final c in q.charges) InfoRow(c.label, '− ${formatPaise(c.amountPaise)}'),
          InfoRow('You receive', formatPaise(q.netDisbursalPaise), emphasize: true, valueColor: AppColors.primary),
          const HairlineDivider(),
          InfoRow('Interest', formatPaise(q.interestPaise)),
          InfoRow('${q.instalments.length} instalments of', formatPaise(q.instalmentPaise)),
          InfoRow('Total to repay', formatPaise(q.totalPayablePaise), emphasize: true),
        ]),
      ),
      const SectionLabel('Details'),
      Panel(
        child: Column(children: [
          if (kfs.bank != null) InfoRow('Payout to', '${kfs.bank!.holderName}\n${kfs.bank!.accountMasked} · ${kfs.bank!.ifsc}'),
          if (kfs.nominee != null) InfoRow('Nominee', '${kfs.nominee!.name} · ${relationships[kfs.nominee!.relationship] ?? kfs.nominee!.relationship}'),
          if (kfs.referralPhone != null) InfoRow('Referrer', kfs.referralPhone!),
          if (kfs.firstDueRule.isNotEmpty) InfoRow('First instalment', kfs.firstDueRule),
        ]),
      ),
    ]);
  }
}

// ════════════════════════════ Fix returned items ════════════════════════════

class FixReturnsScreen extends StatelessWidget {
  const FixReturnsScreen({super.key, required this.loanId});
  final String loanId;

  @override
  Widget build(BuildContext context) => _WithLoan(loanId: loanId, title: 'Update details', builder: (l) => _FixForm(loan: l));
}

class _FixForm extends ConsumerStatefulWidget {
  const _FixForm({required this.loan});
  final Loan loan;

  @override
  ConsumerState<_FixForm> createState() => _FixFormState();
}

class _FixFormState extends ConsumerState<_FixForm> {
  final _c = <String, TextEditingController>{
    for (final k in ['aadhaarNumber', 'panNumber', 'holder', 'account', 'ifsc', 'nomineeName', 'nomineePhone']) k: TextEditingController(),
  };
  String? _relationship;
  final _refs = <DocKind, String>{};
  final _names = <DocKind, String>{};
  final _uploading = <DocKind>{};
  Map<String, String> _errors = const {};
  bool _submitting = false;
  late final String _key = ApiClient.newIdempotencyKey();

  Set<String> get _fields => widget.loan.returns.map((r) => r.field).toSet();
  List<DocKind> get _docs => [for (final f in _fields) ?DocKind.parse(f)];

  @override
  void initState() {
    super.initState();
    _relationship = widget.loan.nominee?.relationship;
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  String _t(String k) => _c[k]!.text.trim();

  Future<void> _pick(DocKind kind) async {
    final file = await pickDocument(context, ref, kind);
    if (file == null || !mounted) return;
    setState(() => _uploading.add(kind));
    try {
      final r = await ref.read(loanRepositoryProvider).uploadDocument(widget.loan.loanId, kind, file);
      if (mounted) {
        setState(() {
          _refs[kind] = r;
          _names[kind] = file.name;
        });
      }
    } on ApiException catch (e) {
      AppToast.error(e.message);
    } finally {
      if (mounted) setState(() => _uploading.remove(kind));
    }
  }

  Future<void> _submit() async {
    final f = _fields;
    final errors = <String, String>{
      if (f.contains('aadhaarNumber') && !isValidAadhaar(_t('aadhaarNumber'))) 'aadhaarNumber': 'Enter your 12-digit Aadhaar number.',
      if (f.contains('panNumber') && !isValidPan(_t('panNumber'))) 'panNumber': 'Enter your 10-character PAN.',
      if (f.contains('bank') && !isValidPersonName(_t('holder'))) 'holder': 'Enter the account holder’s name.',
      if (f.contains('bank') && !isValidAccountNumber(_t('account'))) 'account': 'Account numbers are 9 to 18 digits.',
      if (f.contains('bank') && !isValidIfsc(_t('ifsc'))) 'ifsc': 'Enter the 11-character IFSC.',
      if (f.contains('nominee') && !isValidPersonName(_t('nomineeName'))) 'nomineeName': 'Enter the nominee’s full name.',
      if (f.contains('nominee') && !isValidMobile(_t('nomineePhone'))) 'nomineePhone': 'Enter a 10-digit mobile number.',
    };
    setState(() => _errors = errors);
    if (errors.isNotEmpty || (f.contains('nominee') && _relationship == null) || _docs.any((d) => !_refs.containsKey(d))) return;

    final changes = <String, dynamic>{
      if (f.contains('aadhaarNumber')) 'aadhaarNumber': digitsOnly(_t('aadhaarNumber')),
      if (f.contains('panNumber')) 'panNumber': _t('panNumber').toUpperCase(),
      if (_refs.isNotEmpty) 'documents': {for (final e in _refs.entries) e.key.wire: {'fileRef': e.value}},
      if (f.contains('bank')) 'bank': {'accountHolderName': _t('holder'), 'accountNumber': _t('account'), 'ifsc': _t('ifsc').toUpperCase()},
      if (f.contains('nominee')) 'nominee': Nominee(name: _t('nomineeName'), phone: _t('nomineePhone'), relationship: _relationship!).toJson(),
    };
    setState(() => _submitting = true);
    try {
      await ref.read(loanRepositoryProvider).resubmit(widget.loan.loanId, expectedVersion: widget.loan.version, changes: changes, idempotencyKey: _key);
      refreshLoans(ref, widget.loan.loanId);
      AppToast.success('Thanks, we’ll take another look');
      if (mounted) context.go(AppRoutes.loan(widget.loan.loanId));
    } on ApiException catch (e) {
      AppToast.error(e.message);
      if (e.code == 'VERSION_CONFLICT') refreshLoans(ref, widget.loan.loanId);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  LoanField _field(String key, String label, {TextInputType? keyboard, List<TextInputFormatter>? formatters, TextCapitalization caps = TextCapitalization.none, String? prefix}) =>
      LoanField(label: label, controller: _c[key]!, keyboardType: keyboard, inputFormatters: formatters, textCapitalization: caps, prefixText: prefix, error: _errors[key]);

  @override
  Widget build(BuildContext context) {
    final f = _fields;
    final digits = FilteringTextInputFormatter.digitsOnly;
    final alnum = FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]'));
    return FlowScaffold(
      title: 'Update a few details',
      subtitle: 'Our team asked for these changes. Everything else in your application stays as it is.',
      bottom: PrimaryPillButton(label: 'Send for review', loading: _submitting, onPressed: _uploading.isEmpty ? _submit : null),
      children: [
        Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final r in widget.loan.returns)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Padding(padding: EdgeInsets.only(top: 2), child: Icon(LucideIcons.circleAlert, size: 16, color: Color(0xFFB45309))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r.label, style: LoanStyle.value),
                      Text([r.reason, ?r.note].where((s) => s.isNotEmpty).join(' — '), style: LoanStyle.label),
                    ]),
                  ),
                ]),
              ),
          ]),
        ),
        const SizedBox(height: 20),
        if (f.contains('aadhaarNumber')) _field('aadhaarNumber', 'Aadhaar number', keyboard: TextInputType.number, formatters: [digits, LengthLimitingTextInputFormatter(12)]),
        if (f.contains('panNumber')) _field('panNumber', 'PAN', caps: TextCapitalization.characters, formatters: [alnum, const UpperCaseFormatter(), LengthLimitingTextInputFormatter(10)]),
        for (final d in _docs) ...[
          DocumentTile(kind: d, fileName: _names[d], uploading: _uploading.contains(d), onTap: _uploading.contains(d) ? null : () => _pick(d)),
          const SizedBox(height: 10),
        ],
        if (f.contains('bank')) ...[
          const SectionLabel('Bank account'),
          _field('holder', 'Account holder name', caps: TextCapitalization.words),
          _field('account', 'Account number', keyboard: TextInputType.number, formatters: [digits, LengthLimitingTextInputFormatter(18)]),
          _field('ifsc', 'IFSC', caps: TextCapitalization.characters, formatters: [alnum, LengthLimitingTextInputFormatter(11)]),
        ],
        if (f.contains('nominee')) ...[
          const SectionLabel('Nominee'),
          _field('nomineeName', 'Full name', caps: TextCapitalization.words),
          _field('nomineePhone', 'Mobile number', keyboard: TextInputType.phone, prefix: '+91 ', formatters: [digits, LengthLimitingTextInputFormatter(10)]),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final r in relationships.entries)
              ChoiceChip(
                label: Text(r.value),
                selected: _relationship == r.key,
                onSelected: (_) => setState(() => _relationship = r.key),
                selectedColor: AppColors.primarySubtle,
                side: const BorderSide(color: LoanStyle.line),
                showCheckmark: false,
              ),
          ]),
        ],
      ],
    );
  }
}
