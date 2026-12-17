import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/system_status/presentation/home_page.dart';

abstract final class AppRoutes {
  static const home = '/';
}

GoRouter buildRouter() {
  return GoRouter(
    initialLocation: AppRoutes.home,
    routes: [
      GoRoute(
        path: AppRoutes.home,
        builder: (context, state) => const HomePage(),
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      appBar: AppBar(title: const Text('TopPos')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Page introuvable'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.go(AppRoutes.home),
              child: const Text("Retour à l'accueil"),
            ),
          ],
        ),
      ),
    ),
  );
}
