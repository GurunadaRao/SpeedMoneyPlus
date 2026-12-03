import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/config/app_config.dart';
import 'core/config/firebase_emulator.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/app_toast.dart';
import 'features/push/data/firebase_push_service.dart';
import 'features/push/presentation/push_bootstrap.dart';
import 'features/security/presentation/session_manager.dart';
import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (AppConfig.enableSemantics) SemanticsBinding.instance.ensureSemantics();
  await AppConfig.load();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  await connectFirebaseEmulators();
  FirebasePushService.registerBackgroundHandler();
  final container = ProviderContainer();
  container.read(pushBootstrapProvider);
  runApp(UncontrolledProviderScope(container: container, child: const SpeedMoneyCustomerApp()));
}

class SpeedMoneyCustomerApp extends ConsumerWidget {
  const SpeedMoneyCustomerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      scaffoldMessengerKey: rootMessengerKey,
      routerConfig: router,
      builder: (context, child) => SessionManager(child: child ?? const SizedBox.shrink()),
    );
  }
}
