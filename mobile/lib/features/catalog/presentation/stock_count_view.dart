import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/format/amount.dart';
import '../../auth/presentation/auth_controller.dart';
import 'catalog_providers.dart';
import 'products_page.dart';

/// Historique d'un article (mouvements, du plus récent au plus ancien).
class MovementRow {
  const MovementRow(this.type, this.delta, this.balance, this.reason, this.at);
  factory MovementRow.fromJson(Map<String, dynamic> j) => MovementRow(
    j['type'] as String,
    j['quantityDelta'] as String,
    j['balanceAfter'] as String,
    j['reason'] as String? ?? j['reference'] as String?,
    j['createdAt'] as String,
  );
  final String type;
  final String delta;
  final String balance;
  final String? reason;
  final String at;
}

const movementLabels = {
  'initial': 'Stock initial',
  'receipt': 'Entrée',
  'sale': 'Vente',
  'adjustment': 'Ajustement',
  'loss': 'Perte',
  'damage': 'Casse',
  'count_correction': 'Correction d’inventaire',
};

final movementsProvider = FutureProvider.autoDispose
    .family<List<MovementRow>, ({String branchId, String variantId})>((
      ref,
      p,
    ) async {
      final j = await ref
          .watch(apiClientProvider)
          .send(
            'GET',
            '/stock/movements?branchId=${p.branchId}&variantId=${p.variantId}&pageSize=50',
          );
      return [
        for (final m in j!['items'] as List<dynamic>)
          MovementRow.fromJson(m as Map<String, dynamic>),
      ];
    });

Future<void> showMovementHistory(
  BuildContext context, {
  required String branchId,
  required String variantId,
  required String title,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (_) => DraggableScrollableSheet(
    expand: false,
    initialChildSize: 0.7,
    builder: (ctx, scroll) => Consumer(
      builder: (ctx, ref, _) {
        final rows = ref.watch(
          movementsProvider((branchId: branchId, variantId: variantId)),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Text(
                'Historique — $title',
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
            ),
            Expanded(
              child: rows.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text(errorText(e))),
                data: (items) => items.isEmpty
                    ? const Center(child: Text('Aucun mouvement.'))
                    : ListView.separated(
                        controller: scroll,
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final m = items[i];
                          return ListTile(
                            dense: true,
                            title: Text(movementLabels[m.type] ?? m.type),
                            subtitle: Text(
                              '${m.at.replaceFirst('T', ' ').substring(0, 16)}'
                              '${m.reason == null ? '' : ' · ${m.reason}'}',
                            ),
                            trailing: Text(
                              '${m.delta.startsWith('-') ? '' : '+'}${m.delta}'
                              '  →  ${m.balance}',
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        );
      },
    ),
  ),
);

/// Inventaire physique : ouverture, saisie des quantités comptées, clôture (corrige seulement les écarts).
class CountTab extends ConsumerStatefulWidget {
  const CountTab({super.key, required this.branchId, required this.canAdjust});

  final String branchId;
  final bool canAdjust;

  @override
  ConsumerState<CountTab> createState() => _CountTabState();
}

class _CountTabState extends ConsumerState<CountTab> {
  final _controllers = <String, TextEditingController>{};
  Map<String, dynamic>? _count;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final j = await ref
          .read(apiClientProvider)
          .send(
            'GET',
            '/stock-counts?branchId=${widget.branchId}&status=open&pageSize=1',
          );
      final items = j!['items'] as List<dynamic>;
      setState(() {
        _count = items.isEmpty ? null : items.first as Map<String, dynamic>;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = errorText(e);
        });
      }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      await _load();
      ref.invalidate(balancesProvider(widget.branchId));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(errorText(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) return Center(child: Text(_error!));
    final api = ref.read(apiClientProvider);
    if (_count == null) {
      return Center(
        child: widget.canAdjust
            ? FilledButton.icon(
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Ouvrir un inventaire'),
                onPressed: () => _run(
                  () async => api.send(
                    'POST',
                    '/stock-counts',
                    body: {'branchId': widget.branchId},
                  ),
                ),
              )
            : const Text('Aucun inventaire en cours.'),
      );
    }
    final id = _count!['id'] as String;
    final counted = <String, String>{
      for (final i in _count!['items'] as List<dynamic>)
        (i as Map<String, dynamic>)['variantId'] as String:
            i['countedQty'] as String,
    };
    final balances = ref.watch(balancesProvider(widget.branchId));
    return balances.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text(errorText(e))),
      data: (items) => Column(
        children: [
          Expanded(
            child: ListView.separated(
              itemCount: items.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final b = items[i];
                final c = _controllers.putIfAbsent(
                  b.variantId,
                  () => TextEditingController(text: counted[b.variantId] ?? ''),
                );
                return ListTile(
                  title: Text(b.productName),
                  subtitle: Text('SKU ${b.sku} · système : ${b.quantity}'),
                  trailing: SizedBox(
                    width: 110,
                    child: TextField(
                      controller: c,
                      enabled: widget.canAdjust,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Compté'),
                    ),
                  ),
                );
              },
            ),
          ),
          if (widget.canAdjust)
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Row(
                children: [
                  OutlinedButton(
                    onPressed: () => _run(
                      () async => api.send('POST', '/stock-counts/$id/cancel'),
                    ),
                    child: const Text('Annuler l’inventaire'),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () => _run(() async {
                      final entries = <Map<String, String>>[];
                      for (final e in _controllers.entries) {
                        final v = parseInput(e.value.text, maxDecimals: 3);
                        if (e.value.text.trim().isNotEmpty && v != null) {
                          entries.add({'variantId': e.key, 'countedQty': v});
                        }
                      }
                      if (entries.isNotEmpty) {
                        await api.send(
                          'PUT',
                          '/stock-counts/$id/items',
                          body: {'items': entries},
                        );
                      }
                      await api.send('POST', '/stock-counts/$id/close');
                      _controllers.clear();
                    }),
                    child: const Text('Clôturer et corriger les écarts'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
