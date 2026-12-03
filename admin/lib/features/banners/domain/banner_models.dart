/// A home-carousel banner as the server returns it (`/api/admin/banners`).
class HomeBanner {
  const HomeBanner({
    required this.bannerId,
    required this.title,
    required this.subtitle,
    required this.badgeText,
    required this.ctaLabel,
    required this.ctaRoute,
    required this.active,
    required this.order,
    required this.imageUrl,
  });

  final String bannerId;
  final String title;
  final String subtitle;
  final String badgeText;
  final String ctaLabel;
  final String? ctaRoute;
  final bool active;
  final int order;

  /// Server-relative, versioned (`/api/banners/<id>/image?v=N`); null until a picture is uploaded.
  final String? imageUrl;

  bool get hasImage => imageUrl != null;

  factory HomeBanner.fromJson(Map<String, dynamic> j) => HomeBanner(
        bannerId: j['bannerId'] as String,
        title: j['title'] as String? ?? '',
        subtitle: j['subtitle'] as String? ?? '',
        badgeText: j['badgeText'] as String? ?? '',
        ctaLabel: j['ctaLabel'] as String? ?? '',
        ctaRoute: j['ctaRoute'] as String?,
        active: j['active'] as bool? ?? false,
        order: (j['order'] as num?)?.toInt() ?? 100,
        imageUrl: j['imageUrl'] as String?,
      );
}

/// What the editor sends. The server validates the same limits; these mirror them for instant feedback.
class BannerDraft {
  const BannerDraft({
    required this.title,
    this.subtitle = '',
    this.badgeText = '',
    this.ctaLabel = '',
    this.ctaRoute,
    this.active = false,
    this.order = 100,
  });

  final String title;
  final String subtitle;
  final String badgeText;
  final String ctaLabel;
  final String? ctaRoute;
  final bool active;
  final int order;

  static const maxTitle = 60;
  static const maxSubtitle = 140;
  static const maxBadge = 24;
  static const maxCtaLabel = 24;

  BannerDraft withActive(bool value) => BannerDraft(
      title: title, subtitle: subtitle, badgeText: badgeText, ctaLabel: ctaLabel, ctaRoute: ctaRoute, active: value, order: order);

  Map<String, dynamic> toJson() => {
        'title': title,
        'subtitle': subtitle,
        'badgeText': badgeText,
        'ctaLabel': ctaLabel,
        'ctaRoute': ctaRoute,
        'active': active,
        'order': order,
      };
}

/// In-app screens a banner button may open (server: `CTA_ROUTES`). No outside links.
const bannerDestinations = <String, String>{
  'products': 'Loan products',
  'loans': 'My loans',
  'repayments': 'Repayments',
  'rewards': 'Rewards',
  'help': 'Help & support',
  'profile': 'Profile',
};

/// Largest picture the server accepts.
const maxBannerImageBytes = 700 * 1024;
