import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../../core/offline/outbox.dart';
import '../../catalog/presentation/products_page.dart';
import 'sync_controller.dart';

final _opsProvider = FutureProvider.autoDispose<List<OutboxOp>>((ref) async {
  ref.watch(
    syncControllerProvider.select(
      (s) =>
          (s.counts.pending, s.counts.failed, s.counts.needsReview, s.revision),
    ),
  );
  return (await ref.watch(outboxRepositoryProvider.future)).all();
});

/// Détail de la synchronisation : état global et opérations (jamais supprimées en silence).
class SyncPage extends ConsumerWidget {
  const SyncPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(syncControllerProvider);
    final ops = ref.watch(_opsProvider);
    final d = describe(state);
    return AppShell(
      title: 'Synchronisation',
      showBack: true,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              Card(
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        d.label,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'Réseau : ${switch (state.net) {
                          NetStatus.online => 'en ligne',
                          NetStatus.offline => 'hors ligne',
                          NetStatus.unknown => 'inconnu',
                        }}'
                        '${state.lastSyncAt == null ? '' : ' · dernière synchronisation ${state.lastSyncAt!.toLocal().toString().substring(0, 16)}'}',
                      ),
                      if (state.lastError != null)
                        Text(
                          'Dernière erreur : ${state.lastError}',
                          style: const TextStyle(color: BrandColors.error),
                        ),
                      if (state.restored != null)
                        Padding(
                          padding: const EdgeInsets.only(top: AppSpacing.xs),
                          child: Text(
                            'Le serveur a été rétabli à partir d’une sauvegarde : '
                            '${state.restored} vente(s) gardée(s) sur cet appareil '
                            'ont été renvoyées automatiquement, sans doublon.',
                            key: const Key('restored-notice'),
                          ),
                        ),
                      if (!state.persistent)
                        const Text(
                          'Le stockage local est indisponible : les ventes hors ligne seraient perdues si l\'application est fermée.',
                          style: TextStyle(color: BrandColors.error),
                        ),
                      const SizedBox(height: AppSpacing.sm),
                      FilledButton.icon(
                        key: const Key('sync-now'),
                        onPressed: state.syncing
                            ? null
                            : () => ref
                                  .read(syncControllerProvider.notifier)
                                  .syncNow(),
                        icon: const Icon(Icons.sync),
                        label: const Text('Synchroniser maintenant'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              ops.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Text('$e'),
                data: (list) {
                  final shown = list
                      .where((o) => o.status != OpStatus.synced)
                      .toList();
                  if (shown.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.all(AppSpacing.lg),
                      child: Center(
                        child: Text('Aucune opération en attente.'),
                      ),
                    );
                  }
                  return Card(
                    color: Colors.white,
                    child: Column(
                      children: [for (final o in shown) _OpTile(op: o)],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OpTile extends ConsumerWidget {
  const _OpTile({required this.op});

  final OutboxOp op;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (label, color) = switch (op.status) {
      OpStatus.pending => ('En attente', BrandColors.blue),
      OpStatus.inProgress => ('Envoi en cours', BrandColors.blue),
      OpStatus.needsReview => ('À vérifier', const Color(0xFF7A5200)),
      OpStatus.failed => ('Échec', BrandColors.error),
      OpStatus.synced => ('Synchronisée', BrandColors.success),
    };
    final retriable =
        op.status == OpStatus.needsReview || op.status == OpStatus.failed;
    // Vente d'un collègue : elle part à sa prochaine connexion, ou un responsable la reprend.
    final me = profileOf(ref);
    final otherCompany = me != null && op.tenantId != me.tenantId;
    final other = me != null && (otherCompany || op.sender != me.userId);
    final canTakeOver = other && !otherCompany && me.can('sales.cancel');
    return ListTile(
      key: Key('op-${op.id}'),
      title: Text('Vente ${op.total ?? ''}'),
      subtitle: Text(
        '${op.createdAt.toLocal().toString().substring(0, 16)} · '
        '${op.attempts} tentative(s)'
        '${otherCompany
            ? '\nFaite pour une autre entreprise'
            : other
            ? '\nFaite par un autre employé : partira à sa prochaine connexion'
            : ''}'
        '${op.lastError == null ? '' : '\n${op.lastCode ?? ''} — ${op.lastError}'}',
      ),
      isThreeLine: op.lastError != null || other,
      leading: Icon(Icons.receipt_long_outlined, color: color),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            label,
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
          if (canTakeOver)
            SizedBox(
              height: 28,
              child: TextButton(
                key: Key('take-over-${op.id}'),
                onPressed: () =>
                    ref.read(syncControllerProvider.notifier).takeOver(op.id),
                child: const Text('Reprendre'),
              ),
            )
          else if (retriable && !other)
            SizedBox(
              height: 28,
              child: TextButton(
                key: Key('retry-${op.id}'),
                onPressed: () => ref
                    .read(syncControllerProvider.notifier)
                    .retryOperation(op.id),
                child: const Text('Réessayer'),
              ),
            ),
        ],
      ),
    );
  }
}
