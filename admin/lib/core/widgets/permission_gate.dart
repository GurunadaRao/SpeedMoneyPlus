import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/auth/presentation/auth_providers.dart';
import '../auth/admin_permissions.dart';

/// Shows [child] only to a role holding [permission]; everyone else sees a plain notice. This hides pages from people
/// who could not use them anyway; the server refuses the calls regardless.
class PermissionGate extends ConsumerWidget {
  const PermissionGate({super.key, required this.permission, required this.child});

  final String permission;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(adminProfileProvider).value?.role;
    if (roleCan(role, permission)) return child;
    return const Center(
      child: Padding(padding: EdgeInsets.all(24), child: Text('Your role does not include this area.', textAlign: TextAlign.center)),
    );
  }
}
