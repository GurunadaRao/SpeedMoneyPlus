import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/auth/admin_permissions.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/state/app_state.dart';
import '../../../auth/presentation/auth_providers.dart';
import '../../../console/presentation/console_providers.dart';
import '../../../notary/data/notary_repository.dart' show notaryFilePickerProvider;
import '../../../risk/presentation/screens/risk_screens.dart';
import '../../domain/loan_actions.dart';
import '../../domain/loan_models.dart';
import '../../domain/loans_repository.dart';
import '../loans_providers.dart';
import '../widgets/loan_dialogs.dart';
import '../widgets/loan_document_panels.dart';
import '../widgets/loan_sections.dart';
import '../widgets/loan_stages_bar.dart';
import '../../../../core/ui/index.dart';

/// One loan, everything staff need to decide on it, and the actions the signed-in admin may take.
/// The screen only shows what the server returns and asks the server to act; every result is re-read afterwards.
class LoanDetailScreen extends ConsumerStatefulWidget {
  const LoanDetailScreen({super.key, required this.loanId});

  final String loanId;

  @override
  ConsumerState<LoanDetailScreen> createState() => _LoanDetailScreenState();
}

class _LoanDetailScreenState extends ConsumerState<LoanDetailScreen> {
  bool _busy = false;

  /// The stage the admin picked; null = follow the loan (the first stage not finished).
  LoanStage? _stage;

  void _snack(String message, {bool error = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), backgroundColor: error ? Theme.of(context).colorScheme.error : null));
  }

  /// Runs one server action with a busy lock (no double taps), then reloads the loan. A 401 ends the session;
  /// anything else (including "not allowed") is shown as the server's reason.
  Future<void> _run(Future<void> Function() op, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await op();
      if (!mounted) return;
      refreshLoan(ref, widget.loanId);
      _snack(done);
    } on ApiException catch (e) {
      if (e.status == 401) {
        await ref.read(appSessionProvider.notifier).signOut();
        return;
      }
      if (e.code == 'VERSION_CONFLICT' || e.code == 'ILLEGAL_TRANSITION') refreshLoan(ref, widget.loanId);
      _snack(e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Pictures open inside the app; PDFs go to the phone's PDF viewer. Every link is short-lived and audited.
  Future<void> _openDocument(LoanDocument doc) async {
    try {
      final uri = await ref.read(loansRepositoryProvider).documentLink(widget.loanId, doc.docId);
      if (!mounted) return;
      if (doc.mime.startsWith('image/')) {
        await showImageViewer(context, title: fieldLabel(doc.kind), url: uri);
      } else {
        await _launch(uri);
      }
    } on ApiException catch (e) {
      _snack(e.message, error: true);
    }
  }

  Future<void> _openGenerated(GeneratedDocument g) async {
    try {
      await _launch(await ref.read(loansRepositoryProvider).generatedDocumentLink(g.docId));
    } on ApiException catch (e) {
      _snack(e.message, error: true);
    }
  }

  /// The transfer screenshot opens inside the app; a PDF bank advice goes to the PDF viewer. Audited by the server.
  Future<void> _openPayoutProof() async {
    try {
      final proof = await ref.read(loansRepositoryProvider).payoutProofLink(widget.loanId);
      if (!mounted) return;
      if (proof.mime.startsWith('image/')) {
        await showImageViewer(context, title: 'Payout proof', url: proof.url);
      } else {
        await _launch(proof.url);
      }
    } on ApiException catch (e) {
      _snack(e.message, error: true);
    }
  }

  Future<void> _launch(Uri uri) async {
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) _snack('Could not open the document.', error: true);
  }

  @override
  Widget build(BuildContext context) {
    final detail = ref.watch(loanDetailProvider(widget.loanId));
    final me = ref.watch(adminProfileProvider).value;
    final repo = ref.read(loansRepositoryProvider);

    // The shell supplies the header and the Scaffold; this is only the page body.
    return Column(children: [
      if (_busy) const LinearProgressIndicator(minHeight: 3),
      Expanded(
        child: detail.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => _LoadError(error: e, onRetry: () => refreshLoan(ref, widget.loanId)),
        data: (d) {
          final actions = availableActions(d, role: me?.role, adminId: me?.adminId, payoutSeparation: ref.watch(payoutSeparationProvider));
          final canOpenDocs = roleCan(me?.role, 'pii.read');
          final stage = _stage ?? currentStage(d);
          final identity = LoanIdentity(d, onViewFull: actions.contains(LoanAction.viewIdentity) ? () => showIdentityDialog(context, load: () => repo.viewIdentity(d.loanId)) : null);
          final sections = switch (stage) {
            LoanStage.biodata => [LoanApplicant(d), LoanTerms(d)],
            LoanStage.kyc => [KycDocumentsPanel(d, onView: canOpenDocs ? _openDocument : null), identity],
            LoanStage.review => [LoanChecklist(d), if (roleCan(me?.role, AdminPermission.riskRead)) LoanRiskPanel(loanId: d.loanId), LoanTerms(d)],
            LoanStage.bank => [identity],
            LoanStage.payout => [
                AgreementPanel(
                  d: d,
                  documents: ref.watch(generatedDocumentsProvider(widget.loanId)),
                  onOpen: _openGenerated,
                  onRetry: roleCan(me?.role, 'payments.record') && !_busy
                      ? (g) => _run(() => repo.retryGeneratedDocument(g.docId), 'Queued to be generated again.')
                      : null,
                ),
                LoanTerms(d),
                LoanRepayment(
                  d: d,
                  payments: ref.watch(loanPaymentsProvider(widget.loanId)),
                  onReverse: canReversePayments(me?.role) && !_busy ? (p) => _reverse(p, repo) : null,
                  onViewProof: _openPayoutProof,
                ),
              ],
          };
          return Column(children: [
            Container(
              width: double.infinity,
              decoration: BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerLowest, border: Border(bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant))),
              child: LoanStagesBar(detail: d, selected: stage, onSelect: (s) => setState(() => _stage = s)),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  refreshLoan(ref, widget.loanId);
                  await ref.read(loanDetailProvider(widget.loanId).future);
                },
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    LoanHeader(d),
                    if (actions.isNotEmpty) _Actions(actions: actions, busy: _busy, onAction: (a) => _perform(a, d, repo)),
                    ...sections,
                  ],
                ),
              ),
            ),
          ]);
        },
        ),
      ),
    ]);
  }

  Future<void> _perform(LoanAction action, LoanDetail d, LoansRepository repo) async {
    final id = d.loanId;
    switch (action) {
      case LoanAction.approve:
        if (await showConfirmDialog(context, title: 'Approve this loan?', message: 'This confirms the customer\'s identity documents are verified.', confirmLabel: 'Approve')) {
          await _run(() => repo.approve(id), 'Loan approved.');
        }
      case LoanAction.reject:
        final remarks = await showReasonDialog(context, title: 'Reject this loan', label: 'Reason (shown to the customer)', confirmLabel: 'Reject', destructive: true);
        if (remarks != null) await _run(() => repo.reject(id, remarks: remarks), 'Loan rejected.');
      case LoanAction.returnItems:
        final req = await showReturnDialog(context, fields: returnableNow(d));
        if (req != null) await _run(() => repo.returnFields(id, fields: req.fields, reason: req.reason, note: req.note), 'Sent back to the customer.');
      case LoanAction.clearReturns:
        if (await showConfirmDialog(context, title: 'Withdraw the corrections?', message: 'The customer will no longer be asked to correct these items.', confirmLabel: 'Withdraw')) {
          await _run(() => repo.clearReturns(id, fields: d.returns.map((r) => r.field).toList()), 'Corrections withdrawn.');
        }
      case LoanAction.verifyBank:
        if (await showConfirmDialog(context, title: 'Verify bank details?', message: '${d.bank?.holderName ?? ''}\n${d.bank?.ifsc ?? ''} · ${d.bank?.accountMasked ?? ''}', confirmLabel: 'Verify')) {
          await _run(() => repo.verifyBank(id), 'Bank details verified.');
        }
      case LoanAction.startPayout:
        if (await showConfirmDialog(context, title: 'Start the payout?', message: 'Another team member must confirm it after the money is sent.', confirmLabel: 'Start')) {
          await _run(() => repo.startDisbursement(id), 'Payout started. A different admin must confirm it.');
        }
      case LoanAction.confirmPayout:
        final req = await showPayoutDialog(context, netPaise: d.quote.netDisbursalPaise, pickProof: ref.read(notaryFilePickerProvider));
        if (req != null) {
          await _run(() async {
            final proofFileRef = await repo.uploadPayoutProof(id, bytes: req.proof.bytes, mime: req.proof.mime!);
            await repo.confirmDisbursement(id, utr: req.utr, amountPaise: d.quote.netDisbursalPaise, remarks: req.remarks, proofFileRef: proofFileRef);
          }, 'Payout confirmed with proof. The loan is now active.');
        }
      case LoanAction.addPayoutProof:
        final file = await ref.read(notaryFilePickerProvider)().catchError((_) => null);
        if (file == null || !mounted) return;
        final problem = payoutProofProblem(file);
        if (problem != null) return _snack(problem, error: true);
        if (await showConfirmDialog(context, title: 'Add payout proof?', message: '${file.name}\nThe customer will see this on their loan. It cannot be replaced later.', confirmLabel: 'Add proof')) {
          await _run(() async {
            final fileRef = await repo.uploadPayoutProof(id, bytes: file.bytes, mime: file.mime!);
            await repo.attachPayoutProof(id, fileRef: fileRef);
          }, 'Payout proof added. The customer has been told.');
        }
      case LoanAction.recordPayment:
        final req = await showPaymentDialog(context, outstandingPaise: d.summary?.outstandingPaise ?? 0);
        if (req != null) await _run(() => repo.recordPayment(id, amountPaise: req.amountPaise, channel: req.channel, reference: req.reference), 'Payment recorded.');
      case LoanAction.assignAgent:
        final agent = await showAgentDialog(context, current: d.assignedAgentId);
        if (agent != null) await _run(() => repo.assignAgent(id, agentId: agent.isEmpty ? null : agent), agent.isEmpty ? 'Agent unassigned.' : 'Agent assigned.');
      case LoanAction.viewIdentity:
        break; // opened from the identity card
    }
  }

  Future<void> _reverse(LoanPayment p, LoansRepository repo) async {
    final reason = await showReasonDialog(context, title: 'Reverse this payment?', label: 'Reason', confirmLabel: 'Reverse', destructive: true);
    if (reason != null) await _run(() => repo.reversePayment(p.paymentId, reason: reason), 'Payment reversed.');
  }
}

class _Actions extends StatelessWidget {
  const _Actions({required this.actions, required this.busy, required this.onAction});

  final Set<LoanAction> actions;
  final bool busy;
  final void Function(LoanAction) onAction;

  static const _labels = {
    LoanAction.approve: 'Approve',
    LoanAction.reject: 'Reject',
    LoanAction.returnItems: 'Send back for correction',
    LoanAction.clearReturns: 'Withdraw corrections',
    LoanAction.verifyBank: 'Verify bank details',
    LoanAction.startPayout: 'Start payout',
    LoanAction.confirmPayout: 'Confirm payout',
    LoanAction.addPayoutProof: 'Add payout proof',
    LoanAction.recordPayment: 'Record a payment',
    LoanAction.assignAgent: 'Assign field agent',
  };

  @override
  Widget build(BuildContext context) {
    const primary = {LoanAction.approve, LoanAction.verifyBank, LoanAction.startPayout, LoanAction.confirmPayout, LoanAction.recordPayment};
    final shown = LoanAction.values.where((a) => actions.contains(a) && _labels.containsKey(a));
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: AppCard(
        color: cs.primaryContainer.withValues(alpha: 0.4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Next actions', style: Theme.of(context).textTheme.titleMedium),
          for (final a in shown)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: AppButton(
                label: _labels[a]!,
                expanded: true,
                variant: primary.contains(a)
                    ? AppButtonVariant.primary
                    : (a == LoanAction.reject ? AppButtonVariant.dangerOutlined : AppButtonVariant.secondary),
                onPressed: busy ? null : () => onAction(a),
              ),
            ),
        ]),
      ),
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          child: AppErrorState(
            description: error is ApiException ? (error as ApiException).message : 'Could not load this loan.',
            onRetry: onRetry,
            retryLabel: 'Retry',
          ),
        ),
      );
}
