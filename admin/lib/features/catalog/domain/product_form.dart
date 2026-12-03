import '../../../core/format/money.dart';
import 'catalog_models.dart';

/// Raw text from the product form (amounts in rupees, rates in percent, as a person types them).
class ProductFormInput {
  const ProductFormInput({
    required this.title,
    required this.description,
    required this.status,
    required this.min,
    required this.max,
    required this.step,
    required this.tiers,
    required this.frequencies,
    required this.chargeCodes,
    this.assetThreshold = '',
    this.chips = '',
  });

  final String title;
  final String description;
  final String status;
  final String min;
  final String max;
  final String step;
  final List<({String months, String percent})> tiers;
  final Set<String> frequencies;
  final Set<String> chargeCodes;
  final String assetThreshold;

  /// Quick-pick amounts in rupees, separated by commas or spaces (optional).
  final String chips;
}

({ProductDraft? draft, String? error}) _fail(String message) => (draft: null, error: message);

/// Turns form text into a [ProductDraft], or says what is wrong. Mirrors the server's product rules so people get
/// instant feedback; the server validates again and its answer is always shown.
({ProductDraft? draft, String? error}) buildProductDraft(ProductFormInput i) {
  final title = i.title.trim();
  if (title.length < 2) return _fail('Give the product a title.');

  final min = parseRupeesToPaise(i.min);
  final max = parseRupeesToPaise(i.max);
  final step = parseRupeesToPaise(i.step);
  if (min == null || max == null || step == null || min < 100 || max < 100 || step < 100) return _fail('Enter the minimum, maximum and step amounts in rupees (at least ₹1).');
  if (min > max) return _fail('The maximum must not be below the minimum.');
  if (min % step != 0 || (max - min) % step != 0) return _fail('The minimum and maximum must both be a whole number of steps apart.');

  final chips = <int>[];
  for (final part in i.chips.split(RegExp(r'[,\s]+')).where((s) => s.isNotEmpty)) {
    final a = parseRupeesToPaise(part);
    if (a == null || a < min || a > max || (a - min) % step != 0) return _fail('Each quick-pick amount must be between the minimum and maximum, on a step (₹$part is not).');
    if (chips.contains(a)) return _fail('Each quick-pick amount can appear only once.');
    chips.add(a);
  }
  if (chips.length > 8) return _fail('Offer at most 8 quick-pick amounts.');

  if (i.tiers.isEmpty) return _fail('Add at least one tenure and rate.');
  final tiers = <TierRate>[];
  for (final t in i.tiers) {
    final months = int.tryParse(t.months.trim());
    final bps = parsePercentToBps(t.percent);
    if (months == null || months < 1 || months > 60) return _fail('Tenure must be 1 to 60 months.');
    if (bps == null || bps < 1 || bps > 10000) return _fail('Each rate must be between 0.01% and 100% (the total for the whole tenure).');
    tiers.add(TierRate(tenureMonths: months, flatRateBps: bps));
  }
  if (tiers.map((t) => t.tenureMonths).toSet().length != tiers.length) return _fail('Each tenure can appear only once.');

  if (i.frequencies.isEmpty) return _fail('Choose at least one repayment frequency.');

  int? threshold;
  if (i.assetThreshold.trim().isNotEmpty) {
    threshold = parseRupeesToPaise(i.assetThreshold);
    if (threshold == null || threshold < 100) return _fail('Enter the asset-document threshold in rupees, or leave it empty.');
    if (threshold > max) return _fail('The asset-document threshold cannot be above the maximum amount.');
  }

  return (
    draft: ProductDraft(
      title: title,
      description: i.description.trim(),
      status: i.status,
      minAmountPaise: min,
      maxAmountPaise: max,
      amountStepPaise: step,
      amountChipsPaise: chips..sort(),
      tiers: tiers..sort((a, b) => a.tenureMonths.compareTo(b.tenureMonths)),
      frequencies: ['monthly', 'biweekly'].where(i.frequencies.contains).toList(),
      chargeCodes: i.chargeCodes.toList()..sort(),
      assetDocThresholdPaise: threshold,
    ),
    error: null,
  );
}
