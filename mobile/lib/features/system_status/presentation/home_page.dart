import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../auth/domain/auth_models.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../license/license_banner.dart';
import '../../team/team_page.dart' show teamPermissions;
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

    bool module(String m) => profile?.license?.hasModule(m) ?? false;

    final tiles = <_Tile>[
      if (profile?.can('sales.create') ?? false)
        const _Tile(
          'Vente (caisse)',
          'Encaisser des clients',
          Icons.point_of_sale,
          '/pos',
        ),
      if (profile?.can('cash.manage') ?? false)
        const _Tile(
          'Session de caisse',
          'Ouvrir, contrôler, clôturer',
          Icons.account_balance_wallet_outlined,
          '/cash',
        ),
      if (profile?.can('sales.view') ?? false)
        const _Tile(
          'Historique des ventes',
          'Reçus et annulations',
          Icons.receipt_long_outlined,
          '/sales',
        ),
      if (profile?.can('products.view') ?? false)
        const _Tile(
          'Produits',
          'Catalogue et prix',
          Icons.inventory_2_outlined,
          '/products',
        ),
      if (profile?.can('inventory.view') ?? false)
        const _Tile(
          'Stock',
          'Soldes, alertes, mouvements',
          Icons.warehouse_outlined,
          '/stock',
        ),
      if (module('restaurant') && (profile?.can('sales.create') ?? false))
        const _Tile(
          'Restaurant',
          'Tables, commandes et additions',
          Icons.restaurant_outlined,
          '/restaurant',
        ),
      if (module('restaurant') && (profile?.can('kitchen.manage') ?? false))
        const _Tile(
          'Cuisine',
          'Bons à préparer',
          Icons.soup_kitchen_outlined,
          '/kitchen',
        ),
      if (module('pharmacy') && (profile?.can('inventory.view') ?? false))
        const _Tile(
          'Lots et péremption',
          'Dates, rappels, traçabilité',
          Icons.medication_outlined,
          '/lots',
        ),
      if (teamPermissions.any((p) => profile?.can(p) ?? false))
        const _Tile(
          'Équipe',
          'Employés, rôles, succursales, appareils',
          Icons.badge_outlined,
          '/team',
        ),
    ];

    return AppShell(
      title: 'TopPos',
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              const LicenseBanner(),
              if (profile != null) ...[
                _ProfileCard(profile: profile),
                const SizedBox(height: AppSpacing.lg),
              ],
              if (tiles.isNotEmpty)
                Wrap(
                  spacing: AppSpacing.md,
                  runSpacing: AppSpacing.md,
                  children: [for (final t in tiles) _TileCard(tile: t)],
                ),
              const SizedBox(height: AppSpacing.lg),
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

class _Tile {
  const _Tile(this.title, this.subtitle, this.icon, this.route);

  final String title;
  final String subtitle;
  final IconData icon;
  final String route;
}

class _TileCard extends StatelessWidget {
  const _TileCard({required this.tile});

  final _Tile tile;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 232,
      child: Card(
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push(tile.route),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  backgroundColor: const Color(0xFFE6EDF8),
                  foregroundColor: BrandColors.blue,
                  child: Icon(tile.icon),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  tile.title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  tile.subtitle,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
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
              Expanded(child: Text("Vérification de l'API…")),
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
            Text('Rôle : ${profile.roleLabel}'),
          ],
        ),
      ),
    );
  }
}
