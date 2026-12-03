/// Loan products and charges as the admin API describes them. Money is integer paise, rates are basis points of the
/// TOTAL flat rate for the whole tenure (30% = 3000), exactly as the server stores them.
library;

class TierRate {
  const TierRate({required this.tenureMonths, required this.flatRateBps});

  factory TierRate.fromJson(Map<String, dynamic> j) => TierRate(tenureMonths: (j['tenureMonths'] as num).toInt(), flatRateBps: (j['flatRateBps'] as num).toInt());

  final int tenureMonths;
  final int flatRateBps;

  Map<String, dynamic> toJson() => {'tenureMonths': tenureMonths, 'flatRateBps': flatRateBps};
}

const productStatuses = {'draft': 'Draft (not visible to customers)', 'live': 'Live', 'inactive': 'Inactive (hidden)'};

class LoanProduct {
  const LoanProduct({
    required this.productId,
    required this.title,
    required this.description,
    required this.status,
    required this.minAmountPaise,
    required this.maxAmountPaise,
    required this.amountStepPaise,
    required this.tiers,
    required this.frequencies,
    required this.chargeCodes,
    required this.version,
    this.assetDocThresholdPaise,
    this.amountChipsPaise = const [],
  });

  factory LoanProduct.fromJson(Map<String, dynamic> j) => LoanProduct(
        amountChipsPaise: (j['amountChipsPaise'] as List? ?? const []).map((a) => (a as num).toInt()).toList(),
        productId: j['productId'] as String,
        title: j['title'] as String? ?? '',
        description: j['description'] as String? ?? '',
        status: j['status'] as String? ?? 'draft',
        minAmountPaise: (j['minAmountPaise'] as num).toInt(),
        maxAmountPaise: (j['maxAmountPaise'] as num).toInt(),
        amountStepPaise: (j['amountStepPaise'] as num).toInt(),
        tiers: (j['tiers'] as List? ?? const []).map((t) => TierRate.fromJson((t as Map).cast<String, dynamic>())).toList(),
        frequencies: (j['frequencies'] as List? ?? const []).cast<String>(),
        chargeCodes: (j['chargeCodes'] as List? ?? const []).cast<String>(),
        assetDocThresholdPaise: (j['assetDocThresholdPaise'] as num?)?.toInt(),
        version: (j['version'] as num).toInt(),
      );

  final String productId;
  final String title;
  final String description;
  final String status;
  final int minAmountPaise;
  final int maxAmountPaise;
  final int amountStepPaise;
  final List<TierRate> tiers;
  final List<String> frequencies;
  final List<String> chargeCodes;
  final int? assetDocThresholdPaise;

  /// Quick-pick amounts offered to customers (sorted; may be empty). The amount slider still allows any step.
  final List<int> amountChipsPaise;
  final int version;
}

/// What the product form submits (create) or replaces (update, together with the current `version`).
class ProductDraft {
  const ProductDraft({
    required this.title,
    required this.description,
    required this.status,
    required this.minAmountPaise,
    required this.maxAmountPaise,
    required this.amountStepPaise,
    required this.tiers,
    required this.frequencies,
    required this.chargeCodes,
    this.assetDocThresholdPaise,
    this.amountChipsPaise = const [],
  });

  final String title;
  final String description;
  final String status;
  final int minAmountPaise;
  final int maxAmountPaise;
  final int amountStepPaise;
  final List<TierRate> tiers;
  final List<String> frequencies;
  final List<String> chargeCodes;
  final int? assetDocThresholdPaise;
  final List<int> amountChipsPaise;

  Map<String, dynamic> toJson({int? expectedVersion}) => {
        'title': title,
        'description': description,
        'status': status,
        'minAmountPaise': minAmountPaise,
        'maxAmountPaise': maxAmountPaise,
        'amountStepPaise': amountStepPaise,
        'amountChipsPaise': amountChipsPaise,
        'tiers': tiers.map((t) => t.toJson()).toList(),
        'frequencies': frequencies,
        'chargeCodes': chargeCodes,
        'assetDocThresholdPaise': assetDocThresholdPaise,
        'expectedVersion': ?expectedVersion,
      };
}

/// A fee deducted from the loan payout. `fixed` values are paise; `percent` values are basis points of the principal.
class LoanCharge {
  const LoanCharge({required this.code, required this.label, required this.type, required this.value, required this.active, required this.version});

  factory LoanCharge.fromJson(Map<String, dynamic> j) => LoanCharge(
        code: j['code'] as String,
        label: j['label'] as String? ?? '',
        type: j['type'] as String? ?? 'fixed',
        value: (j['value'] as num).toInt(),
        active: j['active'] == true,
        version: (j['version'] as num).toInt(),
      );

  final String code;
  final String label;
  final String type;
  final int value;
  final bool active;
  final int version;
}
