import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/auth/presentation/auth_controller.dart';
import 'router.dart';
import 'theme/app_theme.dart';

class TopPosApp extends ConsumerStatefulWidget {
  const TopPosApp({super.key});

  @override
  ConsumerState<TopPosApp> createState() => _TopPosAppState();
}

class _TopPosAppState extends ConsumerState<TopPosApp> {
  final _authChanged = ValueNotifier<int>(0);

  // Le routeur doit survivre aux reconstructions du widget (sinon la navigation est réinitialisée).
  late final GoRouter _router = buildRouter(
    readAuth: () => ref.read(authControllerProvider),
    refresh: _authChanged,
  );

  @override
  void initState() {
    super.initState();
    // Reprise de session au démarrage (jeton de rafraîchissement stocké).
    Future.microtask(() => ref.read(authControllerProvider.notifier).restore());
  }

  @override
  void dispose() {
    _router.dispose();
    _authChanged.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authControllerProvider, (previous, next) {
      _authChanged.value++;
    });
    return MaterialApp.router(
      title: 'TopPos',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      routerConfig: _router,
    );
  }
}
