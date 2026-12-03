import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/state/app_state.dart';
import '../data/field_api_repositories.dart';
import '../data/razorpay_online_checkout.dart';
import '../domain/online_checkout.dart';
import '../domain/field_models.dart';
import '../domain/field_repositories.dart';

final fieldRepositoryProvider = Provider<FieldRepository>((ref) => FieldApiRepository(ref.watch(apiClientProvider)));
final performanceRepositoryProvider = Provider<PerformanceRepository>((ref) => PerformanceApiRepository(ref.watch(apiClientProvider)));
final collectionRepositoryProvider = Provider<CollectionRepository>((ref) => CollectionApiRepository(ref.watch(apiClientProvider)));
/// Tests override this with a fake so no platform channel is touched.
final onlineCheckoutProvider = Provider<OnlineCheckout>((ref) => RazorpayOnlineCheckout());
final agentAuthRepositoryProvider =
    Provider<AgentAuthRepository>((ref) => AgentAuthApiRepository(ref.watch(apiClientProvider), ref.watch(firebaseAuthProvider)));

final portfolioProvider = FutureProvider.autoDispose<Portfolio>((ref) => ref.watch(fieldRepositoryProvider).portfolio());
final loanProvider = FutureProvider.autoDispose.family<AgentLoan, String>((ref, id) => ref.watch(fieldRepositoryProvider).loan(id));
final historyProvider = FutureProvider.autoDispose.family<ContactHistory, String>((ref, id) => ref.watch(fieldRepositoryProvider).history(id));
final followUpsProvider = FutureProvider.autoDispose<FollowUps>((ref) => ref.watch(fieldRepositoryProvider).followUps());
final performanceProvider = FutureProvider.autoDispose<Performance>((ref) => ref.watch(performanceRepositoryProvider).performance());
final conductProvider = FutureProvider.autoDispose<Conduct>((ref) => ref.watch(performanceRepositoryProvider).conduct());
final handoversProvider = FutureProvider.autoDispose<List<Handover>>((ref) => ref.watch(collectionRepositoryProvider).handovers());
final agentProfileProvider = FutureProvider.autoDispose<AgentProfile>((ref) => ref.watch(agentAuthRepositoryProvider).me());
