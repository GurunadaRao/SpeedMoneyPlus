import '../../../core/network/api_client.dart';
import '../../ops_common/ops_common.dart';
import '../domain/accounting_models.dart';

class AccountingApiRepository implements AccountingRepository {
  AccountingApiRepository(this._api, this._text);
  final ApiClient _api;
  final TextFetcher _text;

  static Map<String, String> _q(Map<String, String?> m) => {for (final e in m.entries) if (e.value != null) e.key: e.value!};
  static const _base = '/api/admin/accounting';

  @override
  Future<TrialBalance> trialBalance(String? date) async => TrialBalance.fromJson(await _api.get('$_base/trial-balance', query: _q({'date': date})));

  @override
  Future<ProfitAndLoss> pnl({String? from, String? to}) async => ProfitAndLoss.fromJson(await _api.get('$_base/pnl', query: _q({'from': from, 'to': to})));

  @override
  Future<BalanceSheet> balanceSheet(String? date) async => BalanceSheet.fromJson(await _api.get('$_base/balance-sheet', query: _q({'date': date})));

  @override
  Future<InvestorReport> investorReport(String? date) async => InvestorReport.fromJson(await _api.get('$_base/investor-report', query: _q({'date': date})));

  @override
  Future<void> runSnapshot({String? date}) async {
    await _api.post('$_base/snapshots', body: {'date': ?date});
  }

  @override
  Future<String> npaRegisterCsv() => _text.fetch('$_base/exports/npa-register');

  @override
  Future<String> loanBookCsv() => _text.fetch('$_base/exports/loan-book');
}
