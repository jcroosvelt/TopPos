import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'router.dart';
import 'theme/app_theme.dart';

class TopPosApp extends ConsumerStatefulWidget {
  const TopPosApp({super.key});

  @override
  ConsumerState<TopPosApp> createState() => _TopPosAppState();
}

class _TopPosAppState extends ConsumerState<TopPosApp> {
  // Le routeur doit survivre aux reconstructions du widget (sinon la navigation est réinitialisée).
  late final GoRouter _router = buildRouter();

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'TopPos',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      routerConfig: _router,
    );
  }
}
