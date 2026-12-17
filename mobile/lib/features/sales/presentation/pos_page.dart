import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../catalog/domain/catalog_models.dart';
import '../../catalog/presentation/catalog_providers.dart';
import '../../catalog/presentation/products_page.dart';
import '../domain/money.dart';
import '../domain/sales_models.dart';
import 'sales_providers.dart';

/// Écran de caisse : recherche ou scan, panier, encaissement.
class PosPage extends ConsumerStatefulWidget {
  const PosPage({super.key});

  @override
  ConsumerState<PosPage> createState() => _PosPageState();
}

class _PosPageState extends ConsumerState<PosPage> {
  final _search = TextEditingController();
  List<Product> _results = const [];
  String? _error;
  bool _searching = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _find(String query) async {
    final q = query.trim();
    if (q.isEmpty) {
      setState(() => _results = const []);
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
    });
    try {
      final found = await ref
          .read(catalogRepositoryProvider)
          .products(query: q);
      final active = [
        for (final p in found)
          if (p.isActive) p,
      ];
      if (!mounted) return;
      // Un seul article exact (scan) : ajout direct.
      if (active.length == 1 && active.first.variants.length == 1) {
        ref
            .read(cartProvider.notifier)
            .add(active.first, active.first.variants.first);
        _search.clear();
        setState(() => _results = const []);
      } else {
        setState(() => _results = active);
      }
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(currentSessionProvider);
    final cart = ref.watch(cartProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Vente')),
      body: session.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(errorText(e))),
        data: (s) {
          if (s == null) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Ouvrez votre caisse pour vendre.'),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton(
                    onPressed: () => context.push('/cash'),
                    child: const Text('Ouvrir la caisse'),
                  ),
                ],
              ),
            );
          }
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: 'Nom, SKU ou code-barres',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searching
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : null,
                  ),
                  onSubmitted: _find,
                ),
              ),
              if (_error != null) Text(_error!),
              if (_results.isNotEmpty)
                SizedBox(
                  height: 200,
                  child: ListView(
                    children: [
                      for (final p in _results)
                        for (final v in p.variants)
                          ListTile(
                            dense: true,
                            title: Text(
                              v.name == null ? p.name : '${p.name} — ${v.name}',
                            ),
                            subtitle: Text(
                              '${v.sku} · ${v.promoPrice ?? v.salePrice}',
                            ),
                            trailing: const Icon(Icons.add_shopping_cart),
                            onTap: () {
                              ref.read(cartProvider.notifier).add(p, v);
                              _search.clear();
                              setState(() => _results = const []);
                            },
                          ),
                    ],
                  ),
                ),
              const Divider(height: 1),
              Expanded(
                child: cart.isEmpty
                    ? const Center(child: Text('Panier vide'))
                    : ListView(
                        children: [
                          for (final l in cart.lines) _CartTile(line: l),
                        ],
                      ),
              ),
              _Totals(cart: cart),
            ],
          );
        },
      ),
    );
  }
}

class _CartTile extends ConsumerWidget {
  const _CartTile({required this.line});

  final CartLine line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(cartProvider.notifier);
    return ListTile(
      title: Text(line.name),
      subtitle: Text(
        '${line.effectivePrice} × ${line.quantity}'
        '${line.wholesale ? ' (gros)' : ''}',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (line.wholesalePrice != null)
            IconButton(
              tooltip: 'Prix de gros',
              isSelected: line.wholesale,
              icon: const Icon(Icons.sell_outlined),
              onPressed: () => notifier.toggleWholesale(line.variantId),
            ),
          IconButton(
            tooltip: 'Moins',
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: () => _step(notifier, -1000),
          ),
          Text(formatCents(line.totalCents)),
          IconButton(
            tooltip: 'Plus',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => _step(notifier, 1000),
          ),
          IconButton(
            tooltip: 'Retirer',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => notifier.remove(line.variantId),
          ),
        ],
      ),
    );
  }

  void _step(CartNotifier n, int deltaMilli) {
    final cur = parseScaled(line.quantity, 3) ?? 0;
    final next = cur + deltaMilli;
    if (next <= 0) {
      n.remove(line.variantId);
      return;
    }
    final whole = next ~/ 1000;
    final frac = (next % 1000).toString().padLeft(3, '0');
    n.setQuantity(line.variantId, frac == '000' ? '$whole' : '$whole.$frac');
  }
}

class _Totals extends ConsumerWidget {
  const _Totals({required this.cart});

  final CartState cart;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canSell = profileOf(ref)?.can('sales.create') ?? false;
    return Material(
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Taxes (estimation)'),
                Text(formatCents(cart.taxCentsTotal)),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Total', style: Theme.of(context).textTheme.titleLarge),
                Text(
                  formatCents(cart.totalCents),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                TextButton(
                  onPressed: cart.isEmpty
                      ? null
                      : () => ref.read(cartProvider.notifier).clear(),
                  child: const Text('Vider'),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: cart.isEmpty || !canSell
                      ? null
                      : () => _pay(context, ref),
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Encaisser'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pay(BuildContext context, WidgetRef ref) async {
    final methods = await ref.read(paymentMethodsProvider.future);
    if (!context.mounted) return;
    final receipt = await showDialog<Receipt>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PaymentDialog(methods: methods),
    );
    if (receipt == null || !context.mounted) return;
    ref.read(cartProvider.notifier).clear();
    ref.invalidate(salesHistoryProvider);
    unawaited(context.push('/sales/${receipt.id}'));
  }
}

class _PayRow {
  _PayRow(this.methodId, String amount)
    : controller = TextEditingController(text: amount);

  String methodId;
  final TextEditingController controller;
}

class _PaymentDialog extends ConsumerStatefulWidget {
  const _PaymentDialog({required this.methods});

  final List<PaymentMethod> methods;

  @override
  ConsumerState<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends ConsumerState<_PaymentDialog> {
  late final List<_PayRow> _rows;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final cart = ref.read(cartProvider);
    final cash = widget.methods.where((m) => m.isCash);
    final first = cash.isNotEmpty ? cash.first : widget.methods.first;
    _rows = [_PayRow(first.id, formatCents(cart.totalCents))];
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.controller.dispose();
    }
    super.dispose();
  }

  static final _amount = RegExp(r'^\d+(?:[.,]\d{1,2})?$');

  /// Montant saisi en centièmes, ou null si invalide (plus de 2 décimales compris).
  int? _cents(_PayRow r) {
    final t = r.controller.text.trim();
    if (!_amount.hasMatch(t)) return null;
    return parseScaled(t, 2);
  }

  Future<void> _submit() async {
    final cart = ref.read(cartProvider);
    final cents = [for (final r in _rows) _cents(r)];
    if (cents.contains(null) || cents.any((c) => c == 0)) {
      setState(() => _error = 'Montant invalide (2 décimales maximum).');
      return;
    }
    final tendered = cents.fold<int>(0, (a, c) => a + c!);
    if (tendered < cart.totalCents) {
      setState(() => _error = 'Le montant encaissé est insuffisant.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final key = ref.read(cartProvider.notifier).keyForAttempt();
      final receipt = await ref
          .read(salesRepositoryProvider)
          .createSale(
            idempotencyKey: key,
            lines: cart.lines,
            payments: [
              for (var i = 0; i < _rows.length; i++)
                (methodId: _rows[i].methodId, amount: formatCents(cents[i]!)),
            ],
          );
      if (mounted) Navigator.pop(context, receipt);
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
    final cart = ref.watch(cartProvider);
    final cents = [for (final r in _rows) _cents(r) ?? 0];
    final tendered = cents.fold<int>(0, (a, c) => a + c);
    final diff = tendered - cart.totalCents;
    return AlertDialog(
      title: Text('Encaisser ${formatCents(cart.totalCents)}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final r in _rows)
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: r.methodId,
                        items: [
                          for (final m in widget.methods)
                            DropdownMenuItem(value: m.id, child: Text(m.name)),
                        ],
                        onChanged: (v) =>
                            setState(() => r.methodId = v ?? r.methodId),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    SizedBox(
                      width: 110,
                      child: TextField(
                        controller: r.controller,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(labelText: 'Montant'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
              TextButton.icon(
                onPressed: _busy || _rows.length >= 10
                    ? null
                    : () => setState(
                        () => _rows.add(
                          _PayRow(
                            widget.methods.first.id,
                            diff < 0 ? formatCents(-diff) : '',
                          ),
                        ),
                      ),
                icon: const Icon(Icons.add),
                label: const Text('Ajouter un paiement'),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                diff >= 0
                    ? 'Monnaie à rendre : ${formatCents(diff)}'
                    : 'Reste à payer : ${formatCents(-diff)}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.sm),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? 'Enregistrement…' : 'Valider la vente'),
        ),
      ],
    );
  }
}
