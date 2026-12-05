import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/state/app_state.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_theme.dart';
import '../../../../core/widgets/app_card.dart';
import '../../data/terms_repository.dart';
import '../../domain/public_company_info.dart';

/// Tabbed regulatory & legal policies screen (Terms, Privacy, Fair Practices Code, RBI/KFS).
class LegalPoliciesScreen extends ConsumerStatefulWidget {
  const LegalPoliciesScreen({super.key, this.initialTab = 'terms'});

  final String initialTab;

  @override
  ConsumerState<LegalPoliciesScreen> createState() => _LegalPoliciesScreenState();
}

class _LegalPoliciesScreenState extends ConsumerState<LegalPoliciesScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  static const _tabs = [
    (key: 'terms', title: 'Terms of Service', icon: LucideIcons.fileText),
    (key: 'privacy', title: 'Privacy Policy', icon: LucideIcons.shieldCheck),
    (key: 'fpc', title: 'Fair Practices Code', icon: LucideIcons.scale),
    (key: 'rbi', title: 'Lending Disclosures & KFS', icon: LucideIcons.landmark),
  ];

  int _tabIndexFor(String key) {
    final k = key.toLowerCase();
    if (k.contains('privacy')) return 1;
    if (k.contains('fpc') || k.contains('fair')) return 2;
    if (k.contains('rbi') || k.contains('kfs') || k.contains('disclosure')) return 3;
    return 0;
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: _tabs.length,
      vsync: this,
      initialIndex: _tabIndexFor(widget.initialTab),
    );
  }

  @override
  void didUpdateWidget(covariant LegalPoliciesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      _tabController.animateTo(_tabIndexFor(widget.initialTab));
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final company = ref.watch(publicCompanyInfoProvider);
    final fmt = ref.watch(currencyFormatterProvider);
    final loanRange = '${fmt.format(company.minLoanAmount)} to ${fmt.format(company.maxLoanAmount)}';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primaryDark,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(LucideIcons.arrowLeft, color: Colors.white),
          onPressed: () => context.canPop() ? context.pop() : context.go(AppRoutes.dashboard),
        ),
        title: Text(
          'Regulatory & Legal Consent',
          style: AppFont.style(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.white),
        ),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicatorColor: AppColors.primary,
          indicatorWeight: 3,
          labelColor: AppColors.primary,
          unselectedLabelColor: Colors.white70,
          labelStyle: AppFont.style(fontSize: 13, fontWeight: FontWeight.w700),
          unselectedLabelStyle: AppFont.style(fontSize: 13, fontWeight: FontWeight.w500),
          tabs: _tabs
              .map(
                (t) => Tab(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(t.icon, size: 15),
                      const SizedBox(width: 6),
                      Text(t.title),
                    ],
                  ),
                ),
              )
              .toList(),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          const _TermsTab(),
          _PolicyTab(
            sections: [
              _PolicySection(
                title: '1. Data Collection & Encryption',
                body: 'We collect only the personal, KYC, and financial data required to '
                    'underwrite and service your loan. Sensitive identifiers (PAN, Aadhaar, bank '
                    'details) are encrypted at rest and masked in the app UI.',
              ),
              _PolicySection(
                title: '2. Grievance & Data Requests',
                body: 'For privacy inquiries or data access requests, contact '
                    '${company.grievanceEmail} or ${company.supportPhone} (${company.supportHours}).',
              ),
            ],
          ),
          _PolicyTab(
            sections: [
              _PolicySection(
                title: '1. Fair & Transparent Lending',
                body: 'Under ${company.fairPracticesFramework}, all interest rates, processing '
                    'fees, and penal charges are disclosed upfront in plain language before you '
                    'accept any loan offer.',
              ),
              _PolicySection(
                title: '2. Customer Grievance Redressal',
                body: 'If you have any complaint regarding service quality or charges, reach out '
                    'to our grievance officer at ${company.grievanceEmail}.',
              ),
            ],
          ),
          _PolicyTab(
            sections: [
              _PolicySection(
                title: 'Key Fact Statement (KFS) Summary',
                body: 'Prior to loan disbursement, every borrower receives an automated Key Fact '
                    'Statement detailing:\n\n'
                    '• Loan Amount Sanctioned: $loanRange\n'
                    '• Interest Rate: ${company.annualInterestRatePercent.toStringAsFixed(1)}% '
                    'Flat Interest; the all-inclusive APR is shown in your Key Fact Statement\n'
                    '• Repayment Frequency: Monthly UPI payment (5th of each month) or selected schedule\n'
                    '• Penal Charges: ₹${company.penalFlatCharge.toStringAsFixed(0)} flat + '
                    '${company.penalMonthlyPercent.toStringAsFixed(1)}% per month on overdue EMI\n'
                    '• Foreclosure Charges: None. You may prepay or foreclose at any time.',
              ),
              _PolicySection(
                title: 'Lending Partner',
                body: company.registrationDetails,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The Terms and Conditions, loaded from the server (single source). Loading, error with retry, or the clauses.
class _TermsTab extends ConsumerWidget {
  const _TermsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(termsProvider).when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'We could not load the Terms and Conditions. Please check your connection and try again.',
                    textAlign: TextAlign.center,
                    style: AppFont.style(fontSize: 13, color: AppColors.textSecondary, height: 1.5),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: () => ref.invalidate(termsProvider), child: const Text('Retry')),
                ],
              ),
            ),
          ),
          data: (terms) => ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: terms.clauses.length + 1,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, i) {
              if (i == 0) {
                return Text(
                  terms.title,
                  style: AppFont.style(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.primaryDark),
                );
              }
              final c = terms.clauses[i - 1];
              return AppCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${c.number} ${c.title}',
                      style: AppFont.style(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.primaryDark),
                    ),
                    for (final p in c.paragraphs) ...[
                      const SizedBox(height: 8),
                      Text(p, style: AppFont.style(fontSize: 13, color: AppColors.textSecondary, height: 1.5)),
                    ],
                  ],
                ),
              );
            },
          ),
        );
  }
}

class _PolicyTab extends StatelessWidget {
  const _PolicyTab({required this.sections});

  final List<_PolicySection> sections;

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: sections.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final s = sections[index];
        return AppCard(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                s.title,
                style: AppFont.style(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryDark,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                s.body,
                style: AppFont.style(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                  height: 1.5,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PolicySection {
  const _PolicySection({required this.title, required this.body});

  final String title;
  final String body;
}
