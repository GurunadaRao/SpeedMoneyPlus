import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';

/// Regulatory and company metadata displayed on About & Legal policy screens.
class PublicCompanyInfo {
  const PublicCompanyInfo({
    required this.name,
    required this.tagline,
    required this.supportEmail,
    required this.grievanceEmail,
    required this.supportPhone,
    required this.supportHours,
    required this.registrationDetails,
    required this.digitalLendingFramework,
    required this.fairPracticesFramework,
    required this.minLoanAmount,
    required this.maxLoanAmount,
    required this.annualInterestRatePercent,
    required this.penalFlatCharge,
    required this.penalMonthlyPercent,
  });

  final String name;
  final String tagline;
  final String supportEmail;
  final String grievanceEmail;
  final String supportPhone;
  final String supportHours;
  final String registrationDetails;
  final String digitalLendingFramework;
  final String fairPracticesFramework;
  final double minLoanAmount;
  final double maxLoanAmount;
  final double annualInterestRatePercent;
  final double penalFlatCharge;
  final double penalMonthlyPercent;

  static PublicCompanyInfo get defaults => PublicCompanyInfo(
        name: AppConfig.appName,
        tagline: 'Fast, transparent digital lending for personal & micro-enterprise needs.',
        supportEmail: 'support@speedmoney.in',
        grievanceEmail: 'grievance@speedmoney.in',
        supportPhone: '+91 1800-000-0000',
        supportHours: 'Mon–Sat, 9:00 AM – 6:00 PM IST',
        registrationDetails: 'SpeedMoney Finance Pvt. Ltd. (RBI-regulated NBFC partner)',
        digitalLendingFramework: 'RBI Digital Lending Directions',
        fairPracticesFramework: 'RBI Fair Practices Code',
        minLoanAmount: 5000,
        maxLoanAmount: 500000,
        annualInterestRatePercent: 18,
        penalFlatCharge: 250,
        penalMonthlyPercent: 2,
      );
}

final publicCompanyInfoProvider = Provider<PublicCompanyInfo>(
  (ref) => PublicCompanyInfo.defaults,
);
