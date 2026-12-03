import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/state/app_state.dart';
import '../data/auth_api_repository.dart';
import '../domain/auth_repository.dart';

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthApiRepository(ref.watch(apiClientProvider), ref.watch(firebaseAuthProvider)),
);
