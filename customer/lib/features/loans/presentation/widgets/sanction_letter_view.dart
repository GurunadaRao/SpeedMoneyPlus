import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../domain/loan_models.dart';
import 'loan_ui.dart';

/// The Key Facts Statement + Sanction Letter the customer signs, block for block as the server prints it in the PDF
/// (same order, numbering, tables and wording). Wide tables (more than four columns) scroll sideways on a phone.
class SanctionLetterView extends StatelessWidget {
  const SanctionLetterView({super.key, required this.blocks});
  final List<SanctionBlock> blocks;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(LoanStyle.radius), border: Border.all(color: LoanStyle.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final b in blocks) _block(b)]),
      );

  Widget _block(SanctionBlock b) => switch (b.kind) {
        SanctionKind.title => Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 6),
            child: Text(b.text, textAlign: TextAlign.center, style: LoanStyle.title.copyWith(fontSize: 19)),
          ),
        SanctionKind.subtitle => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(b.text, textAlign: TextAlign.center, style: LoanStyle.heading.copyWith(fontSize: 14)),
          ),
        SanctionKind.p => Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              b.text,
              textAlign: b.right ? TextAlign.right : TextAlign.start,
              style: _text.copyWith(fontWeight: b.bold ? FontWeight.w700 : FontWeight.w400, fontStyle: b.italic ? FontStyle.italic : FontStyle.normal),
            ),
          ),
        SanctionKind.table => Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: _SanctionTable(block: b)),
        SanctionKind.accept => _Acceptance(block: b),
        SanctionKind.stamp => Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: _SignatureColumn(placeholder: 'Company digital signature', lines: b.companyLines)),
              const SizedBox(width: 16),
              Expanded(child: _SignatureColumn(placeholder: 'Your signature', lines: b.borrowerLines)),
            ]),
          ),
        SanctionKind.pageBreak => const Padding(padding: EdgeInsets.symmetric(vertical: 14), child: Divider(height: 1, color: LoanStyle.line)),
        SanctionKind.other => const SizedBox.shrink(),
      };
}

final _text = LoanStyle.body.copyWith(fontSize: 13, color: AppColors.textPrimary);

class _SanctionTable extends StatelessWidget {
  const _SanctionTable({required this.block});
  final SanctionBlock block;

  static const _border = BorderSide(color: Color(0xFFB8C2CC));
  static const _colWidth = 96.0;

  @override
  Widget build(BuildContext context) {
    final table = Container(
      decoration: const BoxDecoration(border: Border(top: _border, left: _border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final row in block.rows)
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final c in row)
                Expanded(
                  flex: c.span,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: const BoxDecoration(border: Border(right: _border, bottom: _border)),
                    child: Text(c.text, style: _text.copyWith(fontSize: 11.5, height: 1.3, fontWeight: c.bold ? FontWeight.w700 : FontWeight.w400)),
                  ),
                ),
            ]),
          ),
      ]),
    );
    if (block.cols <= 4) return table;
    return LayoutBuilder(
      builder: (context, box) {
        final width = block.cols * _colWidth;
        if (width <= box.maxWidth) return table;
        return SingleChildScrollView(scrollDirection: Axis.horizontal, child: SizedBox(width: width, child: table));
      },
    );
  }
}

/// One side of the signatures row: a box where the signature picture sits in the PDF, then the signer's lines.
class _SignatureColumn extends StatelessWidget {
  const _SignatureColumn({required this.placeholder, required this.lines});
  final String placeholder;
  final List<SanctionCell> lines;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          height: 56,
          width: double.infinity,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(8), border: Border.all(color: LoanStyle.line)),
          child: Text(placeholder, textAlign: TextAlign.center, style: LoanStyle.label.copyWith(fontSize: 11, fontStyle: FontStyle.italic)),
        ),
        const SizedBox(height: 6),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(l.text, style: _text.copyWith(fontSize: 12, fontWeight: l.bold ? FontWeight.w700 : FontWeight.w400)),
          ),
      ]);
}

class _Acceptance extends StatelessWidget {
  const _Acceptance({required this.block});
  final SanctionBlock block;

  @override
  Widget build(BuildContext context) {
    final signed = block.evidence != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(signed ? Icons.check_box : Icons.check_box_outline_blank, size: 20, color: signed ? AppColors.primary : AppColors.textMuted),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(block.text, style: _text.copyWith(fontWeight: FontWeight.w700)),
            if (signed) Padding(padding: const EdgeInsets.only(top: 2), child: Text(block.evidence!, style: LoanStyle.label.copyWith(fontSize: 12))),
          ]),
        ),
      ]),
    );
  }
}
