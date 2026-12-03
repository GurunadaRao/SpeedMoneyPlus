import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/router/app_routes.dart';
import '../../../../core/ui/index.dart';
import '../../domain/catalog_models.dart';
import '../../domain/product_form.dart';
import '../catalog_providers.dart';

String _rupees(int paise) => paise % 100 == 0 ? '${paise ~/ 100}' : (paise / 100).toStringAsFixed(2);
String _percent(int bps) => bps % 100 == 0 ? '${bps ~/ 100}' : (bps / 100).toString();

/// Create or edit a loan product. Edits replace the whole product and carry its `version`, so two admins can never
/// silently overwrite each other (the server answers "someone else changed this").
class ProductFormScreen extends ConsumerStatefulWidget {
  const ProductFormScreen({super.key, this.product});

  final LoanProduct? product;

  @override
  ConsumerState<ProductFormScreen> createState() => _ProductFormScreenState();
}

class _ProductFormScreenState extends ConsumerState<ProductFormScreen> {
  late final _title = TextEditingController(text: widget.product?.title);
  late final _description = TextEditingController(text: widget.product?.description);
  late final _min = TextEditingController(text: widget.product == null ? '' : _rupees(widget.product!.minAmountPaise));
  late final _max = TextEditingController(text: widget.product == null ? '' : _rupees(widget.product!.maxAmountPaise));
  late final _step = TextEditingController(text: widget.product == null ? '' : _rupees(widget.product!.amountStepPaise));
  late final _chips = TextEditingController(text: widget.product?.amountChipsPaise.map(_rupees).join(', '));
  late final _asset = TextEditingController(text: widget.product?.assetDocThresholdPaise == null ? '' : _rupees(widget.product!.assetDocThresholdPaise!));
  late String _status = widget.product?.status ?? 'draft';
  late final Set<String> _frequencies = {...?widget.product?.frequencies, if (widget.product == null) 'monthly'};
  late final Set<String> _chargeCodes = {...?widget.product?.chargeCodes, if (widget.product == null) ...['platform_charge', 'service_charge']};
  late final List<({TextEditingController months, TextEditingController percent})> _tiers = [
    for (final t in widget.product?.tiers ?? const <TierRate>[]) (months: TextEditingController(text: '${t.tenureMonths}'), percent: TextEditingController(text: _percent(t.flatRateBps))),
  ];
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (_tiers.isEmpty) _addTier();
  }

  @override
  void dispose() {
    for (final c in [_title, _description, _min, _max, _step, _chips, _asset]) {
      c.dispose();
    }
    for (final t in _tiers) {
      t.months.dispose();
      t.percent.dispose();
    }
    super.dispose();
  }

  void _addTier() => _tiers.add((months: TextEditingController(), percent: TextEditingController()));

  Future<void> _save() async {
    final built = buildProductDraft(ProductFormInput(
      title: _title.text,
      description: _description.text,
      status: _status,
      min: _min.text,
      max: _max.text,
      step: _step.text,
      tiers: [for (final t in _tiers) (months: t.months.text, percent: t.percent.text)],
      frequencies: _frequencies,
      chargeCodes: _chargeCodes,
      assetThreshold: _asset.text,
      chips: _chips.text,
    ));
    if (built.draft == null) return setState(() => _error = built.error);

    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      final repo = ref.read(catalogRepositoryProvider);
      final p = widget.product;
      if (p == null) {
        await repo.createProduct(built.draft!);
      } else {
        await repo.updateProduct(p.productId, built.draft!, expectedVersion: p.version);
      }
      ref.invalidate(productsProvider);
      if (mounted) context.go(AppRoutes.products);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(TextEditingController c, String label, {String? hint, String? helper, int maxLines = 1, TextInputType? keyboard}) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _Label(label),
          const SizedBox(height: 6),
          TextField(controller: c, maxLines: maxLines, keyboardType: keyboard, decoration: InputDecoration(hintText: hint, helperText: helper, helperMaxLines: 2)),
        ]),
      );

  /// Side by side on wide screens, stacked on phones.
  Widget _pair(Widget a, Widget b) => LayoutBuilder(
        builder: (context, c) => c.maxWidth < 520
            ? Column(children: [a, b])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]),
      );

  @override
  Widget build(BuildContext context) {
    final charges = ref.watch(chargesProvider).value ?? const <LoanCharge>[];
    final codes = {...charges.map((c) => c.code), ..._chargeCodes}.toList()..sort();
    final wide = MediaQuery.sizeOf(context).width >= 900;
    const number = TextInputType.number;
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: wide ? 40 : 16, vertical: 24),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _SectionCard(
                title: 'Basic Information',
                subtitle: 'Name, description and whether customers can see it.',
                icon: LucideIcons.fileText,
                children: [
                  _field(_title, 'Product title', hint: 'e.g. Salary Advance'),
                  _field(_description, 'Description (shown to customers)', maxLines: 3, hint: 'One or two lines about who this loan is for'),
                  const _Label('Status'),
                  const SizedBox(height: 6),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: _status,
                    items: [for (final e in productStatuses.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                    onChanged: (v) => setState(() => _status = v ?? _status),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              _SectionCard(
                title: 'Loan Amounts',
                subtitle: 'The range customers can borrow, in rupees.',
                icon: LucideIcons.indianRupee,
                children: [
                  _pair(_field(_min, 'Minimum amount (₹)', keyboard: number, hint: '10000'), _field(_max, 'Maximum amount (₹)', keyboard: number, hint: '500000')),
                  _pair(
                    _field(_step, 'Step (₹)', keyboard: number, hint: '5000', helper: 'Customers pick amounts in multiples of this.'),
                    _field(_asset, 'Asset document from (₹, optional)', keyboard: number, helper: 'Loans at or above this need a property/asset document.'),
                  ),
                  _field(_chips, 'Quick-pick amounts (₹, optional)', hint: '10000, 25000, 50000', helper: 'Up to 8, separated by commas. Customers can still pick any step.'),
                ],
              ),
              const SizedBox(height: 20),
              _SectionCard(
                title: 'Tenure Options & Rates',
                subtitle: 'The rate is the TOTAL charged over the whole tenure (30% on ₹10,000 = ₹3,000), not per year.',
                icon: LucideIcons.calendar,
                children: [
                  for (var i = 0; i < _tiers.length; i++) _tierRow(i),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: AppButton(label: 'Add a tenure', icon: LucideIcons.plus, variant: AppButtonVariant.secondary, onPressed: () => setState(_addTier)),
                  ),
                  const SizedBox(height: 20),
                  const _Label('Repayment frequency'),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final f in const ['monthly', 'biweekly'])
                      FilterChip(
                        label: Text(f == 'monthly' ? 'Monthly' : 'Every 15 days'),
                        selected: _frequencies.contains(f),
                        onSelected: (v) => setState(() => v ? _frequencies.add(f) : _frequencies.remove(f)),
                      ),
                  ]),
                ],
              ),
              const SizedBox(height: 20),
              _SectionCard(
                title: 'Charges',
                subtitle: 'Deducted from the payout. Amounts are set on the Charges page.',
                icon: LucideIcons.receipt,
                children: [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final c in codes)
                      FilterChip(
                        label: Text(humanizeCode(c)),
                        selected: _chargeCodes.contains(c),
                        onSelected: (v) => setState(() => v ? _chargeCodes.add(c) : _chargeCodes.remove(c)),
                      ),
                  ]),
                ],
              ),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 16), child: AppAlert(title: _error!, tone: AppAlertTone.danger)),
              const SizedBox(height: 24),
              Row(children: [
                Expanded(
                  child: AppButton(
                    label: 'Cancel',
                    variant: AppButtonVariant.secondary,
                    size: AppButtonSize.lg,
                    expanded: true,
                    onPressed: _saving ? null : () => context.go(AppRoutes.products),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: AppButton(
                    label: widget.product == null ? 'Publish' : 'Save Changes',
                    size: AppButtonSize.lg,
                    expanded: true,
                    isLoading: _saving,
                    onPressed: _saving ? null : _save,
                  ),
                ),
              ]),
              const SizedBox(height: 40),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _tierRow(int i) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
        decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant)),
        child: Row(children: [
          Expanded(child: TextField(controller: _tiers[i].months, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Months'))),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(controller: _tiers[i].percent, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Total rate (%)')),
          ),
          IconButton(
            tooltip: 'Remove',
            icon: Icon(LucideIcons.trash2, size: 18, color: Theme.of(context).colorScheme.error),
            onPressed: _tiers.length == 1
                ? null
                : () => setState(() {
                      final t = _tiers.removeAt(i);
                      t.months.dispose();
                      t.percent.dispose();
                    }),
          ),
        ]),
      );
}

String humanizeCode(String code) {
  final s = code.replaceAll('_', ' ');
  return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
}

/// Archive ProductFormSectionCard: icon tile + title + subtitle, divider, then the fields.
class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.subtitle, required this.icon, required this.children});

  final String title;
  final String subtitle;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AppCard(
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: cs.onPrimaryContainer, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 2),
              Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ]),
          ),
        ]),
        const Divider(height: 32),
        ...children,
      ]),
    );
  }
}
class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(text, style: Theme.of(context).textTheme.titleSmall);
}
