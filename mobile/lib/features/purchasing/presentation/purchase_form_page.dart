import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../core/format/amount.dart';
import '../../catalog/domain/catalog_models.dart';
import '../../operations/currency_picker.dart';
import '../../catalog/presentation/catalog_providers.dart';
import '../../catalog/presentation/products_page.dart';
import '../../finance/presentation/finance_providers.dart';
import '../../sales/presentation/sales_providers.dart';
import '../../sectors/domain/lot_entry.dart';
import '../../sectors/presentation/lot_fields.dart';
import '../domain/purchasing_models.dart';
import 'purchasing_providers.dart';

/// Saisie d'un achat : fournisseur, lignes (article, quantité, coût), paiement éventuel.
/// La réception met le stock à jour ; le non-payé devient une dette fournisseur.
class PurchaseFormPage extends ConsumerStatefulWidget {
  const PurchaseFormPage({super.key});

  @override
  ConsumerState<PurchaseFormPage> createState() => _PurchaseFormPageState();
}

class _PurchaseFormPageState extends ConsumerState<PurchaseFormPage> {
  final _invoice = TextEditingController();
  final _paid = TextEditingController();
  final _lines = <PurchaseLineInput>[];
  String? _supplierId;
  String? _branchId;
  String? _accountId;
  String? _currency;
  bool _updateCost = false;
  String? _error;
  bool _busy = false;

  /// Une clé par saisie : un nouvel essai après réponse perdue ne double jamais l'achat.
  final String _key = newIdempotencyKey();

  @override
  void dispose() {
    _invoice.dispose();
    _paid.dispose();
    super.dispose();
  }

  int get _totalCents => _lines.fold(0, (a, l) {
    final q = _scaled(l.quantity, 3);
    final c = _scaled(l.unitCost, 4);
    return a + ((q * c + 50000) ~/ 100000);
  });

  static int _scaled(String s, int scale) {
    final parts = s.split('.');
    final frac = (parts.length > 1 ? parts[1] : '')
        .padRight(scale, '0')
        .substring(0, scale);
    return int.parse(parts.first) * _pow10(scale) + int.parse(frac);
  }

  static int _pow10(int n) {
    var r = 1;
    for (var i = 0; i < n; i++) {
      r *= 10;
    }
    return r;
  }

  Future<void> _addLine() async {
    final products = await ref.read(productsProvider.future);
    if (!mounted) return;
    final line = await showDialog<PurchaseLineInput>(
      context: context,
      builder: (_) => PurchaseLineDialog(products: products),
    );
    if (line != null) {
      setState(() => _lines.removeWhere((l) => l.variantId == line.variantId));
      setState(() => _lines.add(line));
    }
  }

  Future<void> _submit() async {
    if (_supplierId == null || _branchId == null || _lines.isEmpty) {
      setState(
        () => _error =
            'Fournisseur, succursale et au moins une ligne sont obligatoires.',
      );
      return;
    }
    String? paid;
    if (_paid.text.trim().isNotEmpty) {
      paid = parseInput(_paid.text);
      if (paid == null || !isPositiveAmount(paid) || _accountId == null) {
        setState(
          () => _error = 'Paiement : montant valide et compte obligatoires.',
        );
        return;
      }
    }
    final repo = ref.read(purchasingRepositoryProvider);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await repo.create(
        idempotencyKey: _key,
        supplierId: _supplierId!,
        branchId: _branchId!,
        items: _lines,
        invoiceRef: _invoice.text,
        paidAccountId: paid == null ? null : _accountId,
        paidAmount: paid,
        currency: _currency,
        updateCostPrice: _updateCost,
      );
      if (mounted) context.pop(true);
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
    final accounts = ref.watch(accountsProvider);
    final profile = profileOf(ref);
    _branchId ??= profile?.branchId;
    return AppShell(
      title: 'Nouvel achat',
      showBack: true,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              suppliers.when(
                loading: () => const LinearProgressIndicator(),
                error: (e, _) => Text(errorText(e)),
                data: (list) => DropdownButtonFormField<String>(
                  initialValue: _supplierId,
                  hint: const Text('Fournisseur'),
                  items: [
                    for (final s in list)
                      DropdownMenuItem(value: s.id, child: Text(s.name)),
                  ],
                  onChanged: (v) => setState(() => _supplierId = v),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              branches.when(
                loading: () => const LinearProgressIndicator(),
                error: (e, _) => Text(errorText(e)),
                data: (list) {
                  _branchId ??= list.isEmpty ? null : list.first.id;
                  return DropdownButtonFormField<String>(
                    initialValue: _branchId,
                    hint: const Text('Succursale'),
                    items: [
                      for (final b in list)
                        DropdownMenuItem(value: b.id, child: Text(b.name)),
                    ],
                    onChanged: (v) => setState(() => _branchId = v),
                  );
                },
              ),
              TextField(
                controller: _invoice,
                decoration: const InputDecoration(
                  labelText: 'Référence de facture (facultatif)',
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Articles reçus',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _addLine,
                    icon: const Icon(Icons.add),
                    label: const Text('Ajouter'),
                  ),
                ],
              ),
              if (_lines.isEmpty) const Text('Aucun article.'),
              for (final l in _lines)
                ListTile(
                  dense: true,
                  title: Text(l.label),
                  subtitle: Text(
                    '${l.quantity} × ${l.unitCost}'
                    '${l.lots == null ? '' : ' · lots ${l.lots!.map((x) => x.lotNumber).join(', ')}'}',
                  ),
                  trailing: IconButton(
                    tooltip: 'Retirer',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => setState(() => _lines.remove(l)),
                  ),
                ),
              const Divider(),
              Text(
                'Total estimé : ${showAmount(formatCentsText(_totalCents))}',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: AppSpacing.md),
              accounts.when(
                loading: () => const LinearProgressIndicator(),
                error: (e, _) => const Text(
                  'Comptes indisponibles : l\'achat sera enregistré à crédit.',
                ),
                data: (list) => Column(
                  children: [
                    TextField(
                      controller: _paid,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Payé maintenant (facultatif)',
                        helperText: 'Le reste devient une dette fournisseur',
                      ),
                    ),
                    CurrencyPicker(
                      value: _currency,
                      onChanged: (v) => setState(() => _currency = v),
                    ),
                    DropdownButtonFormField<String>(
                      initialValue: _accountId,
                      hint: const Text('Payé depuis le compte'),
                      items: [
                        for (final a in list)
                          DropdownMenuItem(value: a.id, child: Text(a.name)),
                      ],
                      onChanged: (v) => setState(() => _accountId = v),
                    ),
                  ],
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _updateCost,
                onChanged: (v) => setState(() => _updateCost = v ?? false),
                title: const Text(
                  'Mettre à jour le prix de revient des articles',
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? 'Enregistrement…' : "Enregistrer l'achat"),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Centièmes → « 12.50 » (affichage de l'estimation ; le serveur fait foi).
String formatCentsText(int cents) =>
    '${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';

class PurchaseLineDialog extends StatefulWidget {
  const PurchaseLineDialog({
    super.key,
    required this.products,
    this.withLots = true,
  });

  final List<Product> products;

  /// Faux pour un bon de commande : les lots se saisissent à la réception.
  final bool withLots;

  @override
  State<PurchaseLineDialog> createState() => PurchaseLineDialogState();
}

class PurchaseLineDialogState extends State<PurchaseLineDialog> {
  final _qty = TextEditingController(text: '1');
  final _cost = TextEditingController();
  final _lots = LotFieldsController();
  ({Product product, Variant variant})? _picked;
  String? _error;

  @override
  void dispose() {
    _qty.dispose();
    _cost.dispose();
    _lots.dispose();
    super.dispose();
  }

  String _label(Product p, Variant v) =>
      v.name == null || v.name!.isEmpty ? p.name : '${p.name} — ${v.name}';

  bool get _needsLots =>
      widget.withLots && (_picked?.product.trackLots ?? false);

  void _submit() {
    final qty = parseInput(_qty.text, maxDecimals: 3);
    final cost = parseInput(_cost.text, maxDecimals: 4);
    if (_picked == null ||
        qty == null ||
        !isPositiveAmount(qty) ||
        cost == null) {
      setState(
        () => _error = 'Article, quantité (> 0) et coût valides requis.',
      );
      return;
    }
    final p = _picked!;
    List<LotEntry>? lots;
    if (_needsLots) {
      final r = _lots.read(qty);
      if (r.error != null) {
        setState(() => _error = r.error);
        return;
      }
      lots = r.lots;
    }
    Navigator.pop(
      context,
      PurchaseLineInput(
        variantId: p.variant.id,
        label: _label(p.product, p.variant),
        quantity: qty,
        unitCost: cost,
        lots: lots,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final options = [
      for (final p in widget.products)
        for (final v in p.variants) (product: p, variant: v),
    ];
    return AlertDialog(
      title: const Text('Ajouter un article'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _picked?.variant.id,
                isExpanded: true,
                hint: const Text('Article'),
                items: [
                  for (final o in options)
                    DropdownMenuItem(
                      value: o.variant.id,
                      child: Text(
                        _label(o.product, o.variant),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (id) => setState(() {
                  _picked = options.firstWhere((o) => o.variant.id == id);
                  _cost.text = _picked!.variant.costPrice ?? '';
                }),
              ),
              TextField(
                controller: _qty,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Quantité'),
              ),
              TextField(
                controller: _cost,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Coût unitaire'),
              ),
              if (_needsLots) LotFields(controller: _lots),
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
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Ajouter')),
      ],
    );
  }
}
