import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../catalog/presentation/products_page.dart';
import '../../offline/presentation/sync_controller.dart';
import '../domain/sector_models.dart';
import 'sector_providers.dart';

final _aislesProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>(
      (ref, branchId) => ref.watch(sectorsRepositoryProvider).aisles(branchId),
    );

final _scaleProvider = FutureProvider.autoDispose<Map<String, dynamic>>(
  (ref) => ref.watch(sectorsRepositoryProvider).scale(),
);

/// Supermarché : rayons de la succursale et étiquettes de balance.
class AislesPage extends StatelessWidget {
  const AislesPage({super.key});

  @override
  Widget build(BuildContext context) => AppShell(
    title: 'Rayons et balance',
    child: DefaultTabController(
      length: 2,
      child: Column(
        children: [
          const Material(
            color: Colors.white,
            child: TabBar(
              labelColor: BrandColors.blue,
              indicatorColor: BrandColors.blue,
              tabs: [
                Tab(text: 'Rayons'),
                Tab(text: 'Balance'),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              children: [
                BranchGate(builder: (_, id) => _Aisles(branchId: id)),
                const _Scale(),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _Aisles extends ConsumerWidget {
  const _Aisles({required this.branchId});

  final String branchId;

  /// Après un changement, la caisse reçoit les nouveaux rayons à la synchronisation.
  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() action,
  ) async {
    if (await runAction(context, action)) {
      ref.invalidate(_aislesProvider(branchId));
      await ref.read(syncControllerProvider.notifier).syncNow();
    }
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final code = await askText(
      context,
      title: 'Nouveau rayon',
      label: 'Code (ex. A1)',
      confirm: 'Suivant',
    );
    if (code == null || !context.mounted) return;
    final name = await askText(
      context,
      title: 'Rayon ${code.toUpperCase()}',
      label: 'Nom (ex. Boissons)',
      confirm: 'Créer',
    );
    if (name == null || !context.mounted) return;
    await _run(
      context,
      ref,
      () =>
          ref.read(sectorsRepositoryProvider).createAisle(branchId, code, name),
    );
  }

  Future<void> _place(
    BuildContext context,
    WidgetRef ref,
    Map<String, dynamic> aisle,
  ) async {
    final placed = {
      for (final p in (aisle['products'] as List).cast<Map<String, dynamic>>())
        p['id'] as String,
    };
    final ids = await showDialog<Set<String>>(
      context: context,
      builder: (_) => _ProductsPicker(exclude: placed),
    );
    if (ids == null || ids.isEmpty || !context.mounted) return;
    await _run(
      context,
      ref,
      () => ref
          .read(sectorsRepositoryProvider)
          .placeProducts(aisle['id'] as String, ids.toList()),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final aisles = ref.watch(_aislesProvider(branchId));
    final canEdit = profileOf(ref)?.can('products.edit') ?? false;
    final repo = ref.watch(sectorsRepositoryProvider);
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(
              onPressed: () => _create(context, ref),
              icon: const Icon(Icons.add),
              label: const Text('Nouveau rayon'),
            )
          : null,
      body: aisles.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(errorText(e))),
        data: (list) => list.isEmpty
            ? const Center(child: Text('Aucun rayon.'))
            : ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.md,
                  AppSpacing.md,
                  96,
                ),
                children: [
                  for (final a in list)
                    Card(
                      color: Colors.white,
                      child: ExpansionTile(
                        leading: const Icon(Icons.shelves),
                        title: Text('${a['code']} · ${a['name']}'),
                        subtitle: Text(
                          '${(a['products'] as List).length} produit(s)'
                          '${a['isActive'] == true ? '' : ' · désactivé'}',
                        ),
                        children: [
                          for (final p
                              in (a['products'] as List)
                                  .cast<Map<String, dynamic>>())
                            ListTile(
                              dense: true,
                              title: Text(p['name'] as String),
                              trailing: canEdit
                                  ? IconButton(
                                      tooltip: 'Retirer du rayon',
                                      icon: const Icon(Icons.close),
                                      onPressed: () => _run(
                                        context,
                                        ref,
                                        () => repo.removeFromAisle(
                                          a['id'] as String,
                                          p['id'] as String,
                                        ),
                                      ),
                                    )
                                  : null,
                            ),
                          if (canEdit)
                            Wrap(
                              children: [
                                TextButton.icon(
                                  icon: const Icon(Icons.add),
                                  label: const Text('Placer des produits'),
                                  onPressed: () => _place(context, ref, a),
                                ),
                                TextButton(
                                  onPressed: () async {
                                    final name = await askText(
                                      context,
                                      title: 'Renommer le rayon',
                                      label: 'Nom',
                                      initial: a['name'] as String,
                                    );
                                    if (name == null || !context.mounted) {
                                      return;
                                    }
                                    await _run(
                                      context,
                                      ref,
                                      () => repo.updateAisle(
                                        a['id'] as String,
                                        version: (a['version'] as num).toInt(),
                                        name: name,
                                      ),
                                    );
                                  },
                                  child: const Text('Renommer'),
                                ),
                                TextButton(
                                  onPressed: () => _run(
                                    context,
                                    ref,
                                    () => repo.updateAisle(
                                      a['id'] as String,
                                      version: (a['version'] as num).toInt(),
                                      isActive: a['isActive'] != true,
                                    ),
                                  ),
                                  child: Text(
                                    a['isActive'] == true
                                        ? 'Désactiver'
                                        : 'Réactiver',
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _ProductsPicker extends ConsumerStatefulWidget {
  const _ProductsPicker({required this.exclude});

  final Set<String> exclude;

  @override
  ConsumerState<_ProductsPicker> createState() => _ProductsPickerState();
}

class _ProductsPickerState extends ConsumerState<_ProductsPicker> {
  final _picked = <String>{};
  String _q = '';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Placer des produits'),
    content: SizedBox(
      width: 460,
      height: 460,
      child: ref
          .watch(localCatalogProvider)
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Text(errorText(e)),
            data: (all) {
              final shown = [
                for (final p in all)
                  if (!widget.exclude.contains(p.id) &&
                      (_q.isEmpty || productMatches(p, _q)))
                    p,
              ];
              return Column(
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      labelText: 'Rechercher',
                    ),
                    onChanged: (v) =>
                        setState(() => _q = v.trim().toLowerCase()),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (_, i) => CheckboxListTile(
                        title: Text(shown[i].name),
                        value: _picked.contains(shown[i].id),
                        onChanged: (v) => setState(
                          () => v ?? false
                              ? _picked.add(shown[i].id)
                              : _picked.remove(shown[i].id),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: _picked.isEmpty || _picked.length > 500
            ? null
            : () => Navigator.pop(context, _picked),
        child: Text('Placer (${_picked.length})'),
      ),
    ],
  );
}

class _Scale extends ConsumerWidget {
  const _Scale();

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() action,
  ) async {
    if (await runAction(context, action)) {
      ref.invalidate(_scaleProvider);
      await ref.read(syncControllerProvider.notifier).syncNow();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scale = ref.watch(_scaleProvider);
    final profile = profileOf(ref);
    final canFormats = profile?.can('settings.manage') ?? false;
    final canPlu = profile?.can('products.edit') ?? false;
    final repo = ref.watch(sectorsRepositoryProvider);
    return scale.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text(errorText(e))),
      data: (j) {
        final formats = [
          for (final f in j['formats'] as List)
            ScaleFormat.fromJson(f as Map<String, dynamic>),
        ];
        final plus = (j['plus'] as List).cast<Map<String, dynamic>>();
        return ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            const Text(
              'Étiquette EAN-13 de la balance : préfixe (2 chiffres), code article '
              '(5 chiffres), poids (5 chiffres), clé de contrôle.',
            ),
            const SizedBox(height: AppSpacing.md),
            Text('Préfixes', style: Theme.of(context).textTheme.titleMedium),
            if (formats.isEmpty)
              const Text('Aucun : les étiquettes de poids sont ignorées.'),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                for (final f in formats)
                  InputChip(
                    label: Text('${f.prefix} · ${f.decimals} décimale(s)'),
                    onDeleted: canFormats
                        ? () => _run(
                            context,
                            ref,
                            () => repo.setScaleFormats([
                              for (final o in formats)
                                if (o.prefix != f.prefix) o,
                            ]),
                          )
                        : null,
                  ),
                if (canFormats && formats.length < 10)
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 18),
                    label: const Text('Ajouter un préfixe'),
                    onPressed: () async {
                      final f = await showDialog<ScaleFormat>(
                        context: context,
                        builder: (_) => _FormatDialog(
                          used: {for (final o in formats) o.prefix},
                        ),
                      );
                      if (f == null || !context.mounted) return;
                      await _run(
                        context,
                        ref,
                        () => repo.setScaleFormats([...formats, f]),
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'Codes balance des articles',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (plus.isEmpty)
              const Text(
                "Aucun. Le code se saisit sur la fiche de l'article (Produits).",
              ),
            for (final p in plus)
              ListTile(
                dense: true,
                leading: Text(
                  p['code'] as String,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                title: Text(p['name'] as String),
                trailing: canPlu
                    ? IconButton(
                        tooltip: 'Retirer le code',
                        icon: const Icon(Icons.close),
                        onPressed: () => _run(
                          context,
                          ref,
                          () => repo.setPlu(p['variantId'] as String, null),
                        ),
                      )
                    : null,
              ),
          ],
        );
      },
    );
  }
}

class _FormatDialog extends StatefulWidget {
  const _FormatDialog({required this.used});

  final Set<String> used;

  @override
  State<_FormatDialog> createState() => _FormatDialogState();
}

class _FormatDialogState extends State<_FormatDialog> {
  late final _free = [
    for (var p = 20; p < 30; p++)
      if (!widget.used.contains('$p')) '$p',
  ];
  late String _prefix = _free.first;
  int _decimals = 3;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Préfixe de balance'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DropdownButtonFormField<String>(
          initialValue: _prefix,
          decoration: const InputDecoration(labelText: 'Préfixe'),
          items: [
            for (final p in _free) DropdownMenuItem(value: p, child: Text(p)),
          ],
          onChanged: (v) => _prefix = v!,
        ),
        DropdownButtonFormField<int>(
          initialValue: _decimals,
          decoration: const InputDecoration(labelText: 'Poids lu'),
          items: const [
            DropdownMenuItem(value: 3, child: Text('01250 = 1,250')),
            DropdownMenuItem(value: 2, child: Text('01250 = 12,50')),
            DropdownMenuItem(value: 1, child: Text('01250 = 125,0')),
            DropdownMenuItem(value: 0, child: Text('01250 = 1250')),
          ],
          onChanged: (v) => _decimals = v!,
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(
          context,
          ScaleFormat(prefix: _prefix, decimals: _decimals),
        ),
        child: const Text('Ajouter'),
      ),
    ],
  );
}
