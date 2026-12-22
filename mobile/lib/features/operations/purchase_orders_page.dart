import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/shell/app_shell.dart';
import '../../app/theme/app_theme.dart';
import '../../core/format/amount.dart';
import '../catalog/presentation/catalog_providers.dart';
import '../catalog/presentation/products_page.dart';
import '../purchasing/domain/purchasing_models.dart';
import '../purchasing/presentation/purchase_form_page.dart';
import '../purchasing/presentation/purchasing_providers.dart';
import '../sales/presentation/sales_providers.dart';
import 'operations_providers.dart';

const _statusLabels = {
  'draft': 'Brouillon',
  'ordered': 'Commandé',
  'received': 'Reçu',
  'cancelled': 'Annulé',
};

/// Bons de commande : brouillon → commandé → reçu (devient un achat, stock mis à jour) ou annulé.
class PurchaseOrdersPage extends ConsumerWidget {
  const PurchaseOrdersPage({super.key});

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    Future<void> Function() action,
  ) async {
    try {
      await action();
      ref.invalidate(purchaseOrdersProvider);
      ref.invalidate(purchasesProvider);
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(errorText(e))));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final orders = ref.watch(purchaseOrdersProvider);
    final repo = ref.watch(operationsRepositoryProvider);
    return AppShell(
      title: 'Bons de commande',
      showBack: true,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (_) => const _NewOrderDialog(),
            );
            if (ok == true) ref.invalidate(purchaseOrdersProvider);
          },
          icon: const Icon(Icons.add),
          label: const Text('Nouveau bon'),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 900),
            child: orders.when(
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Text(errorText(e)),
              ),
              data: (list) => list.isEmpty
                  ? const Center(child: Text('Aucun bon de commande.'))
                  : ListView(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      children: [
                        for (final o in list)
                          Card(
                            color: Colors.white,
                            child: ListTile(
                              title: Text(
                                '${o['number']} · ${(o['supplier'] as Map)['name']}',
                              ),
                              subtitle: Text(
                                '${_statusLabels[o['status']] ?? o['status']} · total ${showAmount(o['total'] as String)}',
                              ),
                              trailing: Wrap(
                                spacing: 4,
                                children: [
                                  if (o['status'] == 'draft')
                                    TextButton(
                                      onPressed: () => _run(
                                        context,
                                        ref,
                                        () => repo.orderAction(
                                          o['id'] as String,
                                          'send',
                                        ),
                                      ),
                                      child: const Text('Commander'),
                                    ),
                                  if (o['status'] == 'ordered')
                                    TextButton(
                                      onPressed: () => _run(
                                        context,
                                        ref,
                                        () => repo.receiveOrder(
                                          o['id'] as String,
                                          newIdempotencyKey(),
                                        ),
                                      ),
                                      child: const Text('Réceptionner'),
                                    ),
                                  if (o['status'] == 'draft' ||
                                      o['status'] == 'ordered')
                                    TextButton(
                                      onPressed: () => _run(
                                        context,
                                        ref,
                                        () => repo.orderAction(
                                          o['id'] as String,
                                          'cancel',
                                        ),
                                      ),
                                      child: const Text('Annuler'),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        const SizedBox(height: 80),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NewOrderDialog extends ConsumerStatefulWidget {
  const _NewOrderDialog();
  @override
  ConsumerState<_NewOrderDialog> createState() => _NewOrderDialogState();
}

class _NewOrderDialogState extends ConsumerState<_NewOrderDialog> {
  final _key = newIdempotencyKey();
  final _lines = <PurchaseLineInput>[];
  String? _supplier;
  String? _branch;
  String? _error;
  bool _busy = false;

  Future<void> _add() async {
    final products = await ref.read(productsProvider.future);
    if (!mounted) return;
    final l = await showDialog<PurchaseLineInput>(
      context: context,
      builder: (_) => PurchaseLineDialog(products: products),
    );
    if (l != null) {
      setState(() {
        _lines.removeWhere((x) => x.variantId == l.variantId);
        _lines.add(l);
      });
    }
  }

  Future<void> _save() async {
    if (_supplier == null || _branch == null || _lines.isEmpty) {
      setState(() => _error = 'Fournisseur, succursale et une ligne au moins.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(operationsRepositoryProvider)
          .createOrder(
            key: _key,
            supplierId: _supplier!,
            branchId: _branch!,
            items: _lines,
          );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = errorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final suppliers = ref.watch(suppliersProvider);
    final branches = ref.watch(branchesProvider);
    _branch ??= profileOf(ref)?.branchId;
    return AlertDialog(
      title: const Text('Nouveau bon de commande'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              suppliers.maybeWhen(
                data: (list) => DropdownButtonFormField<String>(
                  initialValue: _supplier,
                  hint: const Text('Fournisseur'),
                  items: [
                    for (final s in list)
                      DropdownMenuItem(value: s.id, child: Text(s.name)),
                  ],
                  onChanged: (v) => setState(() => _supplier = v),
                ),
                orElse: () => const LinearProgressIndicator(),
              ),
              branches.maybeWhen(
                data: (list) => DropdownButtonFormField<String>(
                  initialValue: _branch,
                  hint: const Text('Succursale de réception'),
                  items: [
                    for (final b in list)
                      DropdownMenuItem(value: b.id, child: Text(b.name)),
                  ],
                  onChanged: (v) => setState(() => _branch = v),
                ),
                orElse: () => const LinearProgressIndicator(),
              ),
              const SizedBox(height: AppSpacing.sm),
              for (final l in _lines)
                ListTile(
                  dense: true,
                  title: Text(l.label),
                  subtitle: Text('${l.quantity} × ${l.unitCost}'),
                  trailing: IconButton(
                    tooltip: 'Retirer',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() => _lines.remove(l)),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _add,
                icon: const Icon(Icons.add),
                label: const Text('Ajouter un article'),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}
