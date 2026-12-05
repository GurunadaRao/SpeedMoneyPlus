import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/format/money.dart';
import '../../../../core/theme/app_semantic_colors.dart';
import '../../../../core/ui/app_card.dart';
import '../../domain/loan_models.dart';
import 'loan_status_chip.dart';

final _date = DateFormat('d MMM y');

/// A titled card. All loan sections share this look.
class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.title, required this.child, this.trailing});

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
                if (trailing != null) ...[const SizedBox(width: 8), Flexible(child: trailing!)],
              ]),
              const SizedBox(height: 8),
              const Divider(),
              const SizedBox(height: 8),
              child,
            ],
          ),
        ),
      );
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value, {this.bold = false});
  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
          const SizedBox(width: 12),
          Flexible(
            child: Text(value,
                textAlign: TextAlign.end,
                style: theme.textTheme.bodyMedium?.copyWith(fontWeight: bold ? FontWeight.w700 : FontWeight.w600, color: theme.colorScheme.onSurface)),
          ),
        ],
      ),
    );
  }
}

class LoanHeader extends StatelessWidget {
  const LoanHeader(this.d, {super.key});
  final LoanDetail d;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: d.productTitle,
        trailing: LoanStatusChip(d.status),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _Row('Loan', d.loanId),
          if (d.createdAt != null) _Row('Applied', _date.format(d.createdAt!)),
          if (d.assignedAgentId != null) _Row('Field agent', d.assignedAgentId!),
          if (d.summary?.overdue ?? false) Padding(padding: const EdgeInsets.only(top: 6), child: Text('A payment is overdue', style: TextStyle(color: Theme.of(context).colorScheme.error, fontWeight: FontWeight.w600))),
          if (d.rejectionReason != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Rejected: ${d.rejectionReason}')),
        ]),
      );
}

class LoanTerms extends StatelessWidget {
  const LoanTerms(this.d, {super.key});
  final LoanDetail d;

  @override
  Widget build(BuildContext context) {
    final q = d.quote;
    return SectionCard(
      title: 'Loan terms',
      child: Column(children: [
        _Row('Amount', formatPaise(q.principalPaise)),
        _Row('Tenure', '${d.tenureMonths} months · ${d.frequency}'),
        _Row('Flat rate (total)', formatBps(d.flatRateBps)),
        _Row('Interest', formatPaise(q.interestPaise)),
        for (final c in q.charges) _Row(c.label, '− ${formatPaise(c.amountPaise)}'),
        const Divider(),
        _Row('Paid out to customer', formatPaise(q.netDisbursalPaise), bold: true),
        _Row('Total repayable', formatPaise(q.totalPayablePaise), bold: true),
        _Row('APR (on the amount received)', '${q.aprPercent.toStringAsFixed(1)}%'),
        _Row('Instalments', q.instalments.isEmpty ? '—' : '${q.instalments.length} × about ${formatPaise(q.instalments.first)}'),
      ]),
    );
  }
}

class LoanApplicant extends StatelessWidget {
  const LoanApplicant(this.d, {super.key});
  final LoanDetail d;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Applicant',
        child: Column(children: [
          if (d.applicant case final a?) ...[
            if (a.name.isNotEmpty) _Row('Name', a.name),
            if (a.dob != null) _Row('Date of birth', a.dob!),
            if (a.gender != null) _Row('Gender', a.gender!),
            if (a.phone != null) _Row('Phone', a.phone!),
            if (a.email != null) _Row('Email', a.email!),
            if (a.address != null) _Row('Address', a.address!),
            const Divider(),
          ],
          _Row('Employment', d.employmentType.replaceAll('_', ' ')),
          _Row('Employer', d.employerName),
          _Row('Monthly income', formatPaise(d.monthlyIncomePaise)),
          const Divider(),
          _Row('Nominee', '${d.nomineeName} (${d.nomineeRelationship})'),
          _Row('Nominee phone', d.nomineePhone),
          if (d.referralPhone != null) _Row('Referrer (verified)', d.referralPhone!),
        ]),
      );
}

class LoanChecklist extends StatelessWidget {
  const LoanChecklist(this.d, {super.key});
  final LoanDetail d;

  @override
  Widget build(BuildContext context) {
    final c = d.checklist;
    Widget tick(String label, bool done) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [Icon(done ? LucideIcons.circleCheck : LucideIcons.circle, size: 18, color: done ? context.appColors.success : Theme.of(context).colorScheme.outline), const SizedBox(width: 8), Expanded(child: Text(label))]),
        );
    return SectionCard(
      title: 'Progress',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        tick('Documents submitted', c.documentsSubmitted),
        tick('KYC verified', c.kycVerified),
        tick('Bank details submitted', c.bankSubmitted),
        tick('Bank details verified', c.bankVerified),
        tick('Sanction letter signed${d.agreementSignedAt == null ? '' : ' on ${_date.format(d.agreementSignedAt!)}'}', c.agreementSigned),
        if (d.hasOpenReturns) ...[
          const Divider(),
          Text('Sent back to the customer', style: Theme.of(context).textTheme.titleSmall),
          for (final r in d.returns) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• ${fieldLabel(r.field)} — ${r.reason}${r.note == null ? '' : ' (${r.note})'}')),
        ],
      ]),
    );
  }
}

class LoanIdentity extends StatelessWidget {
  const LoanIdentity(this.d, {super.key, this.onViewFull});
  final LoanDetail d;
  final VoidCallback? onViewFull;

  @override
  Widget build(BuildContext context) => SectionCard(
        title: 'Identity and bank',
        trailing: onViewFull == null ? null : TextButton.icon(onPressed: onViewFull, icon: const Icon(Icons.visibility_outlined, size: 18), label: const Text('View full')),
        child: Column(children: [
          _Row('Aadhaar', d.aadhaarMasked ?? '—'),
          _Row('PAN', d.panMasked ?? '—'),
          if (d.bank != null) ...[
            const Divider(),
            _Row('Account holder', d.bank!.holderName),
            _Row('IFSC', d.bank!.ifsc),
            _Row('Account', d.bank!.accountMasked),
            if (d.bank!.nameMatches == false)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: Theme.of(context).colorScheme.error),
                  const SizedBox(width: 6),
                  const Expanded(child: Text("The account holder's name does not match the customer's name.")),
                ]),
              ),
          ],
        ]),
      );
}

class LoanRepayment extends StatelessWidget {
  const LoanRepayment({super.key, required this.d, required this.payments, this.onReverse, this.onViewProof});
  final LoanDetail d;
  final AsyncValue<List<LoanPayment>> payments;
  final void Function(LoanPayment payment)? onReverse;

  /// Opens the payout proof (screenshot / bank advice); null hides the button.
  final VoidCallback? onViewProof;

  @override
  Widget build(BuildContext context) {
    final s = d.summary;
    if (s == null) return const SizedBox.shrink();
    return SectionCard(
      title: 'Repayment',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _Row('Still owed', formatPaise(s.outstandingPaise), bold: true),
        _Row('Paid so far', formatPaise(s.paidPaise)),
        if (s.nextDueDate != null) _Row('Next due', s.nextDueDate!),
        if (d.disbursement.disbursedAt != null) _Row('Paid out', '${formatPaise(d.disbursement.amountPaise ?? 0)} on ${_date.format(d.disbursement.disbursedAt!)}'),
        if (d.disbursement.utr != null) _Row('Bank UTR', d.disbursement.utr!),
        if (d.disbursement.disbursedAt != null)
          Row(children: [
            Expanded(child: Text(d.disbursement.proof == null ? 'Payout proof: not added yet' : 'Payout proof (visible to the customer)')),
            if (d.disbursement.proof != null && onViewProof != null) TextButton(onPressed: onViewProof, child: const Text('View')),
          ]),
        const Divider(),
        for (final i in d.schedule)
          _Row('${i.n}. ${i.dueDate}', '${formatPaise(i.paidPaise)} of ${formatPaise(i.duePaise)} · ${i.status}'),
        const Divider(),
        Text('Payments', style: Theme.of(context).textTheme.titleSmall),
        payments.when(
          loading: () => const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator()),
          error: (_, _) => const Text('Could not load payments.'),
          data: (list) => list.isEmpty
              ? const Padding(padding: EdgeInsets.only(top: 4), child: Text('None yet.'))
              : Column(children: [
                  for (final p in list)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${formatPaise(p.amountPaise)} · ${p.channel.replaceAll('_', ' ')}${p.reversed ? ' · reversed' : ''}', style: p.reversed ? const TextStyle(decoration: TextDecoration.lineThrough) : null),
                      subtitle: Text('${p.receiptNo}${p.reference == null ? '' : ' · ${p.reference}'}'),
                      trailing: onReverse == null || p.reversed ? null : TextButton(onPressed: () => onReverse!(p), child: const Text('Reverse')),
                    ),
                ]),
        ),
      ]),
    );
  }
}
