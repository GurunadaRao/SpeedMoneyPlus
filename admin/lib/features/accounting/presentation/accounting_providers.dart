import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../ops_common/ops_common.dart';
import '../data/accounting_api_repository.dart';
import '../domain/accounting_models.dart';

final accountingRepositoryProvider =
    Provider<AccountingRepository>((ref) => AccountingApiRepository(ref.watch(apiClientProvider), ref.watch(textFetcherProvider)));

/// The "as of" date for the reports (`YYYY-MM-DD`). null = the server's latest.
class ReportDate extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? v) => state = v;
}

final reportDateProvider = NotifierProvider<ReportDate, String?>(ReportDate.new);

final trialBalanceProvider = FutureProvider.autoDispose<TrialBalance>((ref) => ref.watch(accountingRepositoryProvider).trialBalance(ref.watch(reportDateProvider)), retry: (_, _) => null);
final pnlProvider = FutureProvider.autoDispose<ProfitAndLoss>((ref) => ref.watch(accountingRepositoryProvider).pnl(to: ref.watch(reportDateProvider)), retry: (_, _) => null);
final balanceSheetProvider = FutureProvider.autoDispose<BalanceSheet>((ref) => ref.watch(accountingRepositoryProvider).balanceSheet(ref.watch(reportDateProvider)), retry: (_, _) => null);
final investorReportProvider = FutureProvider.autoDispose<InvestorReport>((ref) => ref.watch(accountingRepositoryProvider).investorReport(ref.watch(reportDateProvider)), retry: (_, _) => null);
