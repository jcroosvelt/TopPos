import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../domain/catalog_models.dart';
import '../../sectors/domain/lot_entry.dart';
import '../../sectors/presentation/lot_fields.dart';
import 'catalog_providers.dart';
import 'products_page.dart';
import 'stock_count_view.dart';

/// Soldes et alertes d'une succursale, avec saisie de mouvements (selon les permissions).
class StockPage extends ConsumerStatefulWidget {
  const StockPage({super.key});

  @override
  ConsumerState<StockPage> createState() => _StockPageState();
}

class _StockPageState extends ConsumerState<StockPage> {
  String? _branchId;

  @override
  Widget build(BuildContext context) {
    final profile = profileOf(ref);
    final branches = ref.watch(branchesProvider);
    final fixed = profile?.branchId;
    final all = branches.asData?.value;
    final auto = all != null && all.length == 1 ? all.first.id : null;
    final branchId = fixed ?? _branchId ?? auto;

    return AppShell(
      title: 'Stock',
      child: DefaultTabController(
        length: 3,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            toolbarHeight: 0,
            backgroundColor: Colors.white,
            bottom: const TabBar(
              labelColor: BrandColors.blue,
              indicatorColor: BrandColors.blue,
              tabs: [
                Tab(text: 'Soldes'),
                Tab(text: 'Alertes'),
                Tab(text: 'Inventaire'),
              ],
            ),
          ),
          body: Column(
            children: [
              if (fixed == null)
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: branches.when(
                    loading: () => const LinearProgressIndicator(),
                    error: (e, _) => Text(errorText(e)),
                    data: (list) => DropdownButtonFormField<String>(
                      initialValue: _branchId ?? auto,
                      decoration: const InputDecoration(
                        labelText: 'Succursale',
                      ),
                      items: [
                        for (final b in list)
                          DropdownMenuItem(value: b.id, child: Text(b.name)),
                      ],
                      onChanged: (v) => setState(() => _branchId = v),
                    ),
                  ),
                ),
              Expanded(
                child: branchId == null
                    ? const Center(child: Text('Choisissez une succursale.'))
                    : TabBarView(
                        children: [
                          _Balances(
                            branchId: branchId,
                            canAdjust:
                                profile?.can('inventory.adjust') ?? false,
                          ),
                          _Alerts(branchId: branchId),
                          CountTab(
                            key: ValueKey(branchId),
                            branchId: branchId,
                            canAdjust:
                                profile?.can('inventory.adjust') ?? false,
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Balances extends ConsumerWidget {
  const _Balances({required this.branchId, required this.canAdjust});

  final String branchId;
  final bool canAdjust;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balances = ref.watch(balancesProvider(branchId));
    return balances.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text(errorText(e))),
      data: (items) => items.isEmpty
          ? const Center(child: Text('Aucun stock enregistré.'))
          : ListView.separated(
              itemCount: items.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final b = items[i];
                return ListTile(
                  title: Text(b.productName),
                  subtitle: Text('SKU ${b.sku}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        b.quantity,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        tooltip: 'Historique',
                        icon: const Icon(Icons.history),
                        onPressed: () => showMovementHistory(
                          context,
                          branchId: branchId,
                          variantId: b.variantId,
                          title: b.productName,
                        ),
                      ),
                    ],
                  ),
                  onTap: canAdjust
                      ? () => showMovementDialog(
                          context,
                          ref,
                          branchId: branchId,
                          variantId: b.variantId,
                          title: b.productName,
                          trackLots: b.trackLots,
                        )
                      : null,
                );
              },
            ),
    );
  }
}

class _Alerts extends ConsumerWidget {
  const _Alerts({required this.branchId});

  final String branchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final alerts = ref.watch(alertsProvider(branchId));
    return alerts.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text(errorText(e))),
      data: (items) => items.isEmpty
          ? const Center(child: Text('Aucune alerte de stock bas.'))
          : ListView.separated(
              itemCount: items.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final a = items[i];
                return ListTile(
                  leading: Icon(
                    Icons.warning_amber,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  title: Text(a.productName),
                  subtitle: Text('SKU ${a.sku} · seuil ${a.minStock}'),
                  trailing: Text(
                    a.quantity,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                );
              },
            ),
    );
  }
}

Future<void> showMovementDialog(
  BuildContext context,
  WidgetRef ref, {
  required String branchId,
  required String variantId,
  required String title,
  bool trackLots = false,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _MovementDialog(
      branchId: branchId,
      variantId: variantId,
      title: title,
      trackLots: trackLots,
      ref: ref,
    ),
  );
}

class _MovementDialog extends StatefulWidget {
  const _MovementDialog({
    required this.branchId,
    required this.variantId,
    required this.title,
    required this.trackLots,
    required this.ref,
  });

  final String branchId;
  final String variantId;
  final String title;
  final bool trackLots;
  final WidgetRef ref;

  @override
  State<_MovementDialog> createState() => _MovementDialogState();
}

class _MovementDialogState extends State<_MovementDialog> {
  final _qty = TextEditingController();
  final _reason = TextEditingController();
  final _lots = LotFieldsController();
  String? _lotId;
  MovementKind _kind = MovementKind.receipt;
  bool _busy = false;
  String? _error;
  // Une clé par saisie : si la réponse se perd et que l'on réessaie, le serveur ne double pas.
  final String _key =
      'mv-${DateTime.now().microsecondsSinceEpoch}-${UniqueKey().hashCode}';

  @override
  void dispose() {
    _qty.dispose();
    _reason.dispose();
    _lots.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final qty = _qty.text.trim();
    if (!quantityPattern.hasMatch(qty) || double.parse(qty) == 0) {
      setState(() => _error = 'Quantité invalide (ex. 5 ou 2.500).');
      return;
    }
    if (_kind.needsReason && _reason.text.trim().isEmpty) {
      setState(() => _error = 'Un motif est obligatoire.');
      return;
    }
    List<LotEntry>? lots;
    if (widget.trackLots && _kind.isEntry) {
      final r = _lots.read(qty);
      if (r.error != null) {
        setState(() => _error = r.error);
        return;
      }
      lots = r.lots;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.ref
          .read(catalogRepositoryProvider)
          .createMovement(
            branchId: widget.branchId,
            variantId: widget.variantId,
            kind: _kind,
            quantity: qty,
            idempotencyKey: _key,
            reason: _reason.text,
            lots: lots,
            lotId: widget.trackLots && !_kind.isEntry ? _lotId : null,
          );
      widget.ref.invalidate(balancesProvider(widget.branchId));
      widget.ref.invalidate(alertsProvider(widget.branchId));
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<MovementKind>(
              initialValue: _kind,
              decoration: const InputDecoration(labelText: 'Type'),
              items: [
                for (final k in MovementKind.values)
                  DropdownMenuItem(value: k, child: Text(k.label)),
              ],
              onChanged: (v) => setState(() => _kind = v!),
            ),
            TextField(
              controller: _qty,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Quantité'),
            ),
            if (widget.trackLots && _kind.isEntry) LotFields(controller: _lots),
            if (widget.trackLots && !_kind.isEntry)
              LotPicker(
                branchId: widget.branchId,
                variantId: widget.variantId,
                value: _lotId,
                onChanged: (v) => setState(() => _lotId = v),
              ),
            TextField(
              controller: _reason,
              decoration: InputDecoration(
                labelText: _kind.needsReason ? 'Motif *' : 'Motif',
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.sm),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}
