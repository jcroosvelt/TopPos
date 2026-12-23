import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/format/amount.dart';
import '../../catalog/domain/catalog_models.dart';
import '../../catalog/presentation/products_page.dart';
import '../domain/sector_models.dart';
import '../domain/sector_pricing.dart';
import 'sector_providers.dart';

final _unitsProvider = FutureProvider.autoDispose
    .family<List<SaleUnit>, String>(
      (ref, id) => ref.watch(sectorsRepositoryProvider).saleUnits(id),
    );

final _tiersProvider = FutureProvider.autoDispose
    .family<List<PriceTier>, String>(
      (ref, id) => ref.watch(sectorsRepositoryProvider).tiers(id),
    );

/// Réglages d'un produit propres aux extensions actives. Rien n'apparaît sans extension.
class ProductSectorSection extends ConsumerWidget {
  const ProductSectorSection({
    required this.product,
    required this.onChanged,
    super.key,
  });

  final Product product;
  final VoidCallback onChanged;

  Future<void> _run(BuildContext context, Future<void> Function() f) async {
    if (await runAction(context, f, done: 'Enregistré.')) onChanged();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = profileOf(ref);
    final canEdit = profile?.can('products.edit') ?? false;
    final repo = ref.watch(sectorsRepositoryProvider);
    final boutique = hasSector(ref, Sector.boutique);
    final pharmacy = hasSector(ref, Sector.pharmacy);
    final hardware = hasSector(ref, Sector.hardware);
    if (!boutique && !pharmacy && !hardware) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(),
        if (boutique && (profile?.can('products.create') ?? false))
          ListTile(
            leading: const Icon(Icons.grid_on),
            title: const Text('Tailles, couleurs et variantes'),
            subtitle: const Text(
              'Créer toutes les combinaisons en une fois et voir leur stock',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (_) => _MatrixDialog(product: product),
              );
              if (ok == true) onChanged();
            },
          ),
        if (pharmacy)
          SwitchListTile(
            secondary: const Icon(Icons.medication_outlined),
            title: const Text('Suivi par lots et péremption'),
            subtitle: const Text(
              'Lot et date exigés à chaque entrée ; le premier périmé sort en premier',
            ),
            value: product.trackLots,
            onChanged: canEdit && (profile?.can('inventory.adjust') ?? false)
                ? (v) => _run(context, () => repo.setLotTracking(product.id, v))
                : null,
          ),
        if (hardware)
          ListTile(
            leading: const Icon(Icons.straighten),
            title: const Text('Vente à la dimension'),
            subtitle: product.unit.allowDecimal
                ? null
                : const Text('Exige une unité décimale (m, m²)'),
            trailing: DropdownButton<String?>(
              value: product.measureKind,
              items: const [
                DropdownMenuItem(child: Text('Non')),
                DropdownMenuItem(value: 'length', child: Text('Longueur')),
                DropdownMenuItem(
                  value: 'area',
                  child: Text('Longueur × largeur'),
                ),
              ],
              onChanged: canEdit && product.unit.allowDecimal
                  ? (v) => _run(context, () => repo.setMeasure(product.id, v))
                  : null,
            ),
          ),
      ],
    );
  }
}

/// Boutons d'une variante : conditionnements, paliers de prix, code balance.
class VariantSectorActions extends ConsumerWidget {
  const VariantSectorActions({
    required this.product,
    required this.variant,
    super.key,
  });

  final Product product;
  final Variant variant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = variantLabel(product, variant);
    final canEdit = profileOf(ref)?.can('products.edit') ?? false;
    final wholesale = hasSector(ref, Sector.wholesale);
    final units = wholesale || hasSector(ref, Sector.hardware);
    final market = hasSector(ref, Sector.supermarket);
    if (!units && !(market && canEdit)) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Wrap(
        spacing: AppSpacing.sm,
        children: [
          if (units)
            ActionChip(
              avatar: const Icon(Icons.inventory_outlined, size: 18),
              label: const Text('Conditionnements'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) =>
                    _UnitsDialog(product: product, variant: variant),
              ),
            ),
          if (wholesale)
            ActionChip(
              avatar: const Icon(Icons.stairs_outlined, size: 18),
              label: const Text('Prix par quantité'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => _TiersDialog(title: title, id: variant.id),
              ),
            ),
          if (market && canEdit && product.unit.allowDecimal)
            ActionChip(
              avatar: const Icon(Icons.scale_outlined, size: 18),
              label: const Text('Code balance'),
              onPressed: () async {
                final code = await askText(
                  context,
                  title: title,
                  label: 'Code balance (5 chiffres)',
                  minLength: 5,
                );
                if (code == null || !context.mounted) return;
                await runAction(
                  context,
                  () => ref
                      .read(sectorsRepositoryProvider)
                      .setPlu(variant.id, code),
                  done: 'Code balance enregistré.',
                );
              },
            ),
        ],
      ),
    );
  }
}

// ───────────── Boutique : grille de variantes ─────────────

class _MatrixDialog extends ConsumerStatefulWidget {
  const _MatrixDialog({required this.product});

  final Product product;

  @override
  ConsumerState<_MatrixDialog> createState() => _MatrixDialogState();
}

class _MatrixDialogState extends ConsumerState<_MatrixDialog> {
  final _names = [
    TextEditingController(text: 'Taille'),
    TextEditingController(text: 'Couleur'),
    TextEditingController(),
  ];
  final _values = List.generate(3, (_) => TextEditingController());
  late final _price = TextEditingController(
    text: widget.product.variants.first.salePrice,
  );
  bool _replace = true;
  bool _busy = false;
  String? _error;
  Map<String, dynamic>? _current;

  @override
  void initState() {
    super.initState();
    ref
        .read(sectorsRepositoryProvider)
        .matrix(widget.product.id)
        .then((m) {
          if (mounted) setState(() => _current = m);
        })
        .catchError((Object e) {
          if (mounted) setState(() => _error = errorText(e));
        });
  }

  @override
  void dispose() {
    for (final c in [..._names, ..._values, _price]) {
      c.dispose();
    }
    super.dispose();
  }

  List<({String name, List<String> values})> get _axes => [
    for (var i = 0; i < 3; i++)
      if (_values[i].text.trim().isNotEmpty)
        (
          name: _names[i].text.trim(),
          values: {
            for (final v in _values[i].text.split(','))
              if (v.trim().isNotEmpty) v.trim(),
          }.toList(),
        ),
  ];

  Future<void> _generate() async {
    final axes = _axes;
    final price = parseInput(_price.text, maxDecimals: 4);
    String? problem;
    if (axes.isEmpty || axes.any((a) => a.name.isEmpty || a.values.isEmpty)) {
      problem = 'Indiquez au moins une caractéristique et ses valeurs.';
    } else if (price == null) {
      problem = 'Prix de vente invalide.';
    } else if (axes.fold<int>(1, (n, a) => n * a.values.length) > 200) {
      problem = '200 combinaisons au maximum.';
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await ref
          .read(sectorsRepositoryProvider)
          .generateMatrix(
            widget.product.id,
            axes: axes,
            salePrice: price!,
            replaceDefault: _replace,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${r['created']} variante(s) créée(s), ${r['skipped']} déjà présente(s).',
          ),
        ),
      );
      Navigator.pop(context, true);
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
    final n = _axes.fold<int>(1, (n, a) => n * a.values.length);
    final variants = [
      for (final v in (_current?['variants'] as List? ?? const []))
        if ((v as Map<String, dynamic>)['isActive'] == true &&
            (v['options'] as List).isNotEmpty)
          v,
    ];
    return AlertDialog(
      title: Text(widget.product.name),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final v in variants)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${v['name']}'),
                  subtitle: Text('SKU ${v['sku']} · ${v['salePrice'] ?? ''}'),
                  trailing: Text('Stock ${shortQty(v['stock'] as String)}'),
                ),
              if (variants.isNotEmpty) const Divider(),
              const Text('Valeurs séparées par des virgules (ex. S, M, L).'),
              for (var i = 0; i < 3; i++)
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _names[i],
                        decoration: const InputDecoration(
                          labelText: 'Caractéristique',
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      flex: 3,
                      child: TextField(
                        key: Key('matrix-values-$i'),
                        controller: _values[i],
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(labelText: 'Valeurs'),
                      ),
                    ),
                  ],
                ),
              TextField(
                controller: _price,
                decoration: const InputDecoration(labelText: 'Prix de vente'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _replace,
                onChanged: (v) => setState(() => _replace = v ?? false),
                title: const Text(
                  'Désactiver la variante sans caractéristique',
                ),
              ),
              if (_axes.isNotEmpty) Text('$n combinaison(s).'),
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
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
        FilledButton(
          onPressed: _busy ? null : _generate,
          child: const Text('Créer les variantes'),
        ),
      ],
    );
  }
}

// ───────────── Conditionnements ─────────────

class _UnitsDialog extends ConsumerStatefulWidget {
  const _UnitsDialog({required this.product, required this.variant});

  final Product product;
  final Variant variant;

  @override
  ConsumerState<_UnitsDialog> createState() => _UnitsDialogState();
}

class _UnitsDialogState extends ConsumerState<_UnitsDialog> {
  final _name = TextEditingController();
  final _factor = TextEditingController();
  final _price = TextEditingController();
  final _barcode = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _factor, _price, _barcode]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await f();
      ref.invalidate(_unitsProvider(widget.variant.id));
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    final factor = parseInput(_factor.text, maxDecimals: 3);
    final price = _price.text.trim().isEmpty
        ? null
        : parseInput(_price.text, maxDecimals: 4);
    if (_name.text.trim().isEmpty ||
        factor == null ||
        !isPositiveAmount(factor) ||
        (_price.text.trim().isNotEmpty && price == null)) {
      setState(() => _error = 'Nom et contenu (> 0) obligatoires.');
      return;
    }
    await _run(() async {
      await ref
          .read(sectorsRepositoryProvider)
          .createSaleUnit(
            widget.variant.id,
            name: _name.text.trim(),
            factor: factor,
            salePrice: price,
            barcode: _barcode.text.trim().isEmpty ? null : _barcode.text.trim(),
          );
      for (final c in [_name, _factor, _price, _barcode]) {
        c.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final units = ref.watch(_unitsProvider(widget.variant.id));
    final profile = profileOf(ref);
    final canEdit = profile?.can('products.edit') ?? false;
    final canPrice = profile?.can('products.edit_price') ?? false;
    final base = widget.product.unit.code;
    return AlertDialog(
      title: Text(variantLabel(widget.product, widget.variant)),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              units.when(
                loading: () => const LinearProgressIndicator(),
                error: (e, _) => Text(errorText(e)),
                data: (list) => Column(
                  children: [
                    if (list.isEmpty) const Text('Aucun conditionnement.'),
                    for (final u in list)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${u.name} = ${shortQty(u.factor)} $base'),
                        subtitle: Text(
                          [
                            u.salePrice == null
                                ? 'Prix : contenu × prix unitaire'
                                : 'Prix : ${showAmount(u.salePrice!)}',
                            ?u.barcode,
                          ].join(' · '),
                        ),
                        value: u.isActive,
                        onChanged: canEdit && !_busy
                            ? (v) => _run(
                                () => ref
                                    .read(sectorsRepositoryProvider)
                                    .setSaleUnitActive(u, v),
                              )
                            : null,
                      ),
                  ],
                ),
              ),
              if (canEdit) ...[
                const Divider(),
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(
                    labelText: 'Nom (ex. Carton)',
                  ),
                ),
                TextField(
                  controller: _factor,
                  decoration: InputDecoration(labelText: 'Contenu ($base)'),
                ),
                if (canPrice)
                  TextField(
                    controller: _price,
                    decoration: const InputDecoration(
                      labelText: 'Prix du conditionnement (facultatif)',
                    ),
                  ),
                TextField(
                  controller: _barcode,
                  decoration: const InputDecoration(
                    labelText: 'Code-barres (facultatif)',
                  ),
                ),
              ],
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
        if (canEdit)
          FilledButton(
            onPressed: _busy ? null : _add,
            child: const Text('Ajouter'),
          ),
      ],
    );
  }
}

// ───────────── Paliers de prix ─────────────

class _TiersDialog extends ConsumerStatefulWidget {
  const _TiersDialog({required this.title, required this.id});

  final String title;
  final String id;

  @override
  ConsumerState<_TiersDialog> createState() => _TiersDialogState();
}

class _TiersDialogState extends ConsumerState<_TiersDialog> {
  final _qty = TextEditingController();
  final _price = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _qty.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _save(List<PriceTier> tiers) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(sectorsRepositoryProvider).setTiers(widget.id, tiers);
      _qty.clear();
      _price.clear();
      ref.invalidate(_tiersProvider(widget.id));
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tiers = ref.watch(_tiersProvider(widget.id));
    final list = tiers.asData?.value ?? const <PriceTier>[];
    final canPrice = profileOf(ref)?.can('products.edit_price') ?? false;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              "Le prix s'applique à toute la quantité vendue dès le seuil atteint.",
            ),
            if (tiers.isLoading) const LinearProgressIndicator(),
            if (tiers.hasError) Text(errorText(tiers.error!)),
            for (final t in list)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Dès ${shortQty(t.minQuantity)} : ${showAmount(t.unitPrice)}',
                ),
                trailing: canPrice
                    ? IconButton(
                        tooltip: 'Supprimer ce palier',
                        icon: const Icon(Icons.close),
                        onPressed: _busy
                            ? null
                            : () => _save([
                                for (final o in list)
                                  if (o != t) o,
                              ]),
                      )
                    : null,
              ),
            if (canPrice)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _qty,
                      decoration: const InputDecoration(
                        labelText: 'À partir de',
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: TextField(
                      controller: _price,
                      decoration: const InputDecoration(
                        labelText: 'Prix unitaire',
                      ),
                    ),
                  ),
                ],
              ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
        if (canPrice)
          FilledButton(
            // Tant que les paliers actuels ne sont pas lus, enregistrer les écraserait.
            onPressed: _busy || !tiers.hasValue
                ? null
                : () {
                    final q = parseInput(_qty.text, maxDecimals: 3);
                    final p = parseInput(_price.text, maxDecimals: 4);
                    if (q == null || !isPositiveAmount(q) || p == null) {
                      setState(
                        () => _error = 'Quantité et prix valides requis.',
                      );
                      return;
                    }
                    _save([...list, PriceTier(minQuantity: q, unitPrice: p)]);
                  },
            child: const Text('Ajouter'),
          ),
      ],
    );
  }
}
