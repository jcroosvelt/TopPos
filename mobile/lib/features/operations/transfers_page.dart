import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/shell/app_shell.dart';
import '../../app/theme/app_theme.dart';
import '../../core/format/amount.dart';
import '../catalog/domain/catalog_models.dart';
import '../catalog/presentation/catalog_providers.dart';
import '../catalog/presentation/products_page.dart';
import '../finance/presentation/finance_providers.dart';
import '../sales/presentation/sales_providers.dart';
import 'operations_providers.dart';

/// Transferts : stock entre succursales et argent entre comptes financiers.
class TransfersPage extends ConsumerWidget {
  const TransfersPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stock = ref.watch(stockTransfersProvider);
    final money = ref.watch(accountTransfersProvider);
    Widget section(
      String title,
      String action,
      Future<bool?> Function() open,
      AsyncValue<List<Map<String, dynamic>>> data,
      String Function(Map<String, dynamic>) line,
      VoidCallback refresh,
    ) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  if (await open() == true) refresh();
                },
                icon: const Icon(Icons.swap_horiz),
                label: Text(action),
              ),
            ],
          ),
          data.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => Text(errorText(e)),
            data: (list) => list.isEmpty
                ? const Text('Aucun transfert.')
                : Card(
                    color: Colors.white,
                    child: Column(
                      children: [
                        for (final t in list)
                          ListTile(dense: true, title: Text(line(t))),
                      ],
                    ),
                  ),
          ),
        ],
      );
    }

    return AppShell(
      title: 'Transferts',
      showBack: true,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              section(
                'Stock entre succursales',
                'Transférer du stock',
                () => showDialog<bool>(
                  context: context,
                  builder: (_) => const _StockTransferDialog(),
                ),
                stock,
                (t) =>
                    '${t['number']} · ${(t['from'] as Map)['name']} → ${(t['to'] as Map)['name']} · ${(t['items'] as List).length} article(s)',
                () => ref.invalidate(stockTransfersProvider),
              ),
              const SizedBox(height: AppSpacing.lg),
              section(
                'Argent entre comptes',
                'Virement',
                () => showDialog<bool>(
                  context: context,
                  builder: (_) => const _AccountTransferDialog(),
                ),
                money,
                (t) =>
                    '${showAmount(t['amount'] as String)} · ${t['note'] ?? 'virement'}',
                () {
                  ref.invalidate(accountTransfersProvider);
                  ref.invalidate(accountsProvider);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountTransferDialog extends ConsumerStatefulWidget {
  const _AccountTransferDialog();
  @override
  ConsumerState<_AccountTransferDialog> createState() =>
      _AccountTransferDialogState();
}

class _AccountTransferDialogState
    extends ConsumerState<_AccountTransferDialog> {
  final _key = newIdempotencyKey();
  final _amount = TextEditingController();
  String? _from;
  String? _to;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = parseInput(_amount.text);
    if (_from == null ||
        _to == null ||
        amount == null ||
        !isPositiveAmount(amount)) {
      setState(() => _error = 'Deux comptes et un montant valide.');
      return;
    }
    try {
      await ref
          .read(operationsRepositoryProvider)
          .accountTransfer(_key, _from!, _to!, amount);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => _error = errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider);
    return AlertDialog(
      title: const Text('Virement entre comptes'),
      content: SizedBox(
        width: 420,
        child: accounts.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => Text(errorText(e)),
          data: (list) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final isFrom in [true, false])
                DropdownButtonFormField<String>(
                  initialValue: isFrom ? _from : _to,
                  hint: Text(isFrom ? 'Compte source' : 'Compte destination'),
                  items: [
                    for (final a in list)
                      DropdownMenuItem(value: a.id, child: Text(a.name)),
                  ],
                  onChanged: (v) =>
                      setState(() => isFrom ? _from = v : _to = v),
                ),
              TextField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Montant'),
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
        FilledButton(onPressed: _save, child: const Text('Virer')),
      ],
    );
  }
}

class _StockTransferDialog extends ConsumerStatefulWidget {
  const _StockTransferDialog();
  @override
  ConsumerState<_StockTransferDialog> createState() =>
      _StockTransferDialogState();
}

class _StockTransferDialogState extends ConsumerState<_StockTransferDialog> {
  final _key = newIdempotencyKey();
  final _qty = TextEditingController(text: '1');
  String? _from;
  String? _to;
  String? _variant;
  String? _error;

  @override
  void dispose() {
    _qty.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final qty = parseInput(_qty.text, maxDecimals: 3);
    if (_from == null ||
        _to == null ||
        _variant == null ||
        qty == null ||
        !isPositiveAmount(qty)) {
      setState(() => _error = 'Deux succursales, un article et une quantité.');
      return;
    }
    try {
      await ref.read(operationsRepositoryProvider).stockTransfer(
        _key,
        _from!,
        _to!,
        [(variantId: _variant!, quantity: qty)],
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => _error = errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final branches = ref.watch(branchesProvider);
    final products = ref.watch(productsProvider);
    final options = <({String id, String label})>[
      for (final p in products.asData?.value ?? const <Product>[])
        for (final v in p.variants)
          (
            id: v.id,
            label: v.name == null || v.name!.isEmpty
                ? p.name
                : '${p.name} — ${v.name}',
          ),
    ];
    return AlertDialog(
      title: const Text('Transfert de stock'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final isFrom in [true, false])
                DropdownButtonFormField<String>(
                  initialValue: isFrom ? _from : _to,
                  hint: Text(isFrom ? 'Succursale source' : 'Destination'),
                  items: [
                    for (final b in branches.asData?.value ?? const <Branch>[])
                      DropdownMenuItem(value: b.id, child: Text(b.name)),
                  ],
                  onChanged: (v) =>
                      setState(() => isFrom ? _from = v : _to = v),
                ),
              DropdownButtonFormField<String>(
                initialValue: _variant,
                isExpanded: true,
                hint: const Text('Article'),
                items: [
                  for (final o in options)
                    DropdownMenuItem(
                      value: o.id,
                      child: Text(o.label, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => _variant = v),
              ),
              TextField(
                controller: _qty,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Quantité'),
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
        FilledButton(onPressed: _save, child: const Text('Transférer')),
      ],
    );
  }
}
