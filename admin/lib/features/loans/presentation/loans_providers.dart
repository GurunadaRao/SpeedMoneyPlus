import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../notary/data/notary_repository.dart' show notaryHttpClientProvider;
import '../data/loans_api_repository.dart';
import '../domain/loan_models.dart';
import '../domain/loans_repository.dart';

/// The only place the concrete repository is chosen; override in tests with a fake.
final loansRepositoryProvider = Provider<LoansRepository>((ref) => LoansApiRepository(ref.watch(apiClientProvider), ref.watch(notaryHttpClientProvider)));

class LoanQueueState {
  const LoanQueueState({required this.items, this.nextCursor, this.loadingMore = false, this.loadMoreFailed = false});

  final List<LoanListItem> items;
  final int? nextCursor;
  final bool loadingMore;
  final bool loadMoreFailed;

  bool get hasMore => nextCursor != null;

  LoanQueueState copyWith({List<LoanListItem>? items, int? nextCursor, bool? loadingMore, bool? loadMoreFailed}) => LoanQueueState(
        items: items ?? this.items,
        nextCursor: nextCursor ?? this.nextCursor,
        loadingMore: loadingMore ?? this.loadingMore,
        loadMoreFailed: loadMoreFailed ?? this.loadMoreFailed,
      );
}

/// One paged queue per status (`null` = every application), newest first.
class LoanQueueController extends AsyncNotifier<LoanQueueState> {
  LoanQueueController(this.status);

  final LoanStatus? status;

  @override
  Future<LoanQueueState> build() async {
    final page = await ref.read(loansRepositoryProvider).list(status: status);
    return LoanQueueState(items: page.items, nextCursor: page.nextCursor);
  }

  Future<void> loadMore() async {
    final current = state.value;
    if (current == null || !current.hasMore || current.loadingMore) return;
    state = AsyncData(current.copyWith(loadingMore: true, loadMoreFailed: false));
    try {
      final page = await ref.read(loansRepositoryProvider).list(status: status, cursor: current.nextCursor);
      state = AsyncData(LoanQueueState(items: [...current.items, ...page.items], nextCursor: page.nextCursor));
    } on ApiException {
      state = AsyncData(current.copyWith(loadingMore: false, loadMoreFailed: true));
    }
  }
}

final loanQueueProvider = AsyncNotifierProvider.autoDispose.family<LoanQueueController, LoanQueueState, LoanStatus?>(
  LoanQueueController.new,
  retry: (_, _) => null, // an error is shown with a Retry button instead of looping
);

final loanDetailProvider = FutureProvider.autoDispose.family<LoanDetail, String>(
  (ref, loanId) => ref.watch(loansRepositoryProvider).detail(loanId),
  retry: (_, _) => null,
);

final loanPaymentsProvider = FutureProvider.autoDispose.family<List<LoanPayment>, String>(
  (ref, loanId) => ref.watch(loansRepositoryProvider).payments(loanId),
  retry: (_, _) => null,
);

final generatedDocumentsProvider = FutureProvider.autoDispose.family<List<GeneratedDocument>, String>(
  (ref, loanId) => ref.watch(loansRepositoryProvider).generatedDocuments(loanId),
  retry: (_, _) => null,
);

/// After any change the loan, its payments and the queue are re-read from the server (the server is the truth).
void refreshLoan(WidgetRef ref, String loanId) {
  ref.invalidate(loanDetailProvider(loanId));
  ref.invalidate(loanPaymentsProvider(loanId));
  ref.invalidate(generatedDocumentsProvider(loanId));
  ref.invalidate(loanQueueProvider);
}
