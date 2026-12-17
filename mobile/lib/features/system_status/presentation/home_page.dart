import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../auth/domain/auth_models.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../auth/presentation/brand_logo.dart';
import '../domain/api_health.dart';
import 'system_status_providers.dart';

/// Écran d'accueil de la Phase 0 : démontre le raccordement Flutter ⇄ API.
/// Les modules métier (caisse, produits, stocks…) arrivent dans les phases suivantes.
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final health = ref.watch(apiHealthProvider);
    final auth = ref.watch(authControllerProvider);
    final profile = auth is Authenticated ? auth.profile : null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('TopPos'),
        actions: [
          if (profile != null)
            IconButton(
              tooltip: 'Se déconnecter',
              icon: const Icon(Icons.logout),
              onPressed: () =>
                  ref.read(authControllerProvider.notifier).logout(),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              const Center(child: BrandLogo(height: 72)),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Point de vente et gestion commerciale',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.lg),
              if (profile != null) ...[
                _ProfileCard(profile: profile),
                const SizedBox(height: AppSpacing.md),
                if (profile.can('sales.create'))
                  ListTile(
                    leading: const Icon(Icons.point_of_sale),
                    title: const Text('Vente (caisse)'),
                    onTap: () => context.push('/pos'),
                  ),
                if (profile.can('cash.manage'))
                  ListTile(
                    leading: const Icon(Icons.account_balance_wallet_outlined),
                    title: const Text('Session de caisse'),
                    onTap: () => context.push('/cash'),
                  ),
                if (profile.can('sales.view'))
                  ListTile(
                    leading: const Icon(Icons.receipt_long_outlined),
                    title: const Text('Historique des ventes'),
                    onTap: () => context.push('/sales'),
                  ),
                if (profile.can('products.view'))
                  ListTile(
                    leading: const Icon(Icons.inventory_2_outlined),
                    title: const Text('Produits'),
                    onTap: () => context.push('/products'),
                  ),
                if (profile.can('inventory.view'))
                  ListTile(
                    leading: const Icon(Icons.warehouse_outlined),
                    title: const Text('Stock'),
                    onTap: () => context.push('/stock'),
                  ),
              ],
              _ApiStatusCard(
                health: health,
                onRetry: () => ref.invalidate(apiHealthProvider),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ApiStatusCard extends StatelessWidget {
  const _ApiStatusCard({required this.health, required this.onRetry});

  final AsyncValue<ApiHealth> health;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: health.when(
          loading: () => const Row(
            children: [
              SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: AppSpacing.md),
              Text("Vérification de l'API…"),
            ],
          ),
          error: (error, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.cloud_off,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  const Text(
                    'API injoignable',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                error is HealthCheckException
                    ? error.message
                    : 'Une erreur est survenue.',
              ),
              const SizedBox(height: AppSpacing.md),
              FilledButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Réessayer'),
              ),
            ],
          ),
          data: (data) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.cloud_done, color: BrandColors.success),
                  SizedBox(width: AppSpacing.sm),
                  Text(
                    'API joignable',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text('Service : ${data.service}'),
              Text('Version : ${data.version}'),
              Text('Latence : ${data.latency.inMilliseconds} ms'),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.profile});

  final UserProfile profile;

  @override
  Widget build(BuildContext context) {
    final perms = profile.permissions.toList()..sort();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              profile.fullName,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(profile.email),
            Text('Rôle : ${profile.roleCode}'),
            const SizedBox(height: AppSpacing.sm),
            Text('${perms.length} permission(s)'),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.xs,
              children: [for (final p in perms) Chip(label: Text(p))],
            ),
          ],
        ),
      ),
    );
  }
}
