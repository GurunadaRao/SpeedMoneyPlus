import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../data/inbox_api_repository.dart';
import '../domain/inbox_repository.dart';

final inboxRepositoryProvider = Provider<InboxRepository>((ref) => InboxApiRepository(ref.watch(apiClientProvider)));

final notificationsProvider = FutureProvider.autoDispose<NotificationFeed>((ref) => ref.watch(inboxRepositoryProvider).notifications());
final loanDocumentsProvider =
    FutureProvider.autoDispose.family<List<LoanDocument>, String>((ref, loanId) => ref.watch(inboxRepositoryProvider).documents(loanId));
