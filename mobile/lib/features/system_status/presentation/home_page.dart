import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../domain/api_health.dart';
import 'system_status_providers.dart';

/// Écran d'accueil de la Phase 0 : démontre le raccordement Flutter ⇄ API.
/// Les modules métier (caisse, produits, stocks…) arrivent dans les phases suivantes.
class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final health = ref.watch(apiHealthProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('TopPos')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              Text(
                'Point de vente et gestion commerciale',
                style: Theme.of(context).textTheme.titleMedium,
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
