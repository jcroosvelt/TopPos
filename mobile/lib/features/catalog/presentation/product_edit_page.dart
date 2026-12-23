import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../domain/catalog_models.dart';
import 'catalog_providers.dart';
import '../../sectors/presentation/product_sector_section.dart';
import 'products_page.dart';

final productProvider = FutureProvider.autoDispose.family<Product, String>(
  (ref, id) => ref.watch(catalogRepositoryProvider).getProduct(id),
);

/// Modification d'un produit et gestion de ses variantes (concurrence optimiste via `version`).
class ProductEditPage extends ConsumerStatefulWidget {
  const ProductEditPage({required this.productId, super.key});

  final String productId;

  @override
  ConsumerState<ProductEditPage> createState() => _ProductEditPageState();
}

class _ProductEditPageState extends ConsumerState<ProductEditPage> {
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _error = null);
    try {
      await action();
      ref.invalidate(productProvider(widget.productId));
      ref.invalidate(productsProvider);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  Future<void> _editProduct(Product p) async {
    final name = TextEditingController(text: p.name);
    var track = p.trackStock;
    var active = p.isActive;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Modifier le produit'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Nom'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Suivre le stock'),
                value: track,
                onChanged: (v) => set(() => track = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Actif'),
                value: active,
                onChanged: (v) => set(() => active = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    await _run(
      () => ref
          .read(catalogRepositoryProvider)
          .updateProduct(
            p.id,
            version: p.version,
            name: name.text,
            trackStock: track,
            isActive: active,
          ),
    );
  }

  /// Création (`variant == null`) ou modification d'une variante.
  Future<void> _editVariant(Product p, Variant? v) async {
    final canPrice = profileOf(ref)?.can('products.edit_price') ?? false;
    final name = TextEditingController(text: v?.name ?? '');
    final sale = TextEditingController(text: v?.salePrice ?? '');
    final cost = TextEditingController(text: v?.costPrice ?? '');
    final min = TextEditingController(text: v?.minStock ?? '');
    final sku = TextEditingController();
    final barcode = TextEditingController();
    var active = v?.isActive ?? true;
    String? local;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(v == null ? 'Nouvelle variante' : 'Modifier la variante'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: const InputDecoration(
                    labelText: 'Libellé (ex. Rouge / L)',
                  ),
                ),
                TextField(
                  controller: sale,
                  enabled: v == null || canPrice,
                  decoration: const InputDecoration(labelText: 'Prix de vente'),
                ),
                TextField(
                  controller: cost,
                  enabled: v == null || canPrice,
                  decoration: const InputDecoration(labelText: "Prix d'achat"),
                ),
                TextField(
                  controller: min,
                  decoration: const InputDecoration(
                    labelText: "Seuil d'alerte",
                  ),
                ),
                if (v == null) ...[
                  TextField(
                    controller: sku,
                    decoration: const InputDecoration(
                      labelText: 'SKU (généré si vide)',
                    ),
                  ),
                  TextField(
                    controller: barcode,
                    decoration: const InputDecoration(labelText: 'Code-barres'),
                  ),
                ] else
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Active'),
                    value: active,
                    onChanged: (x) => set(() => active = x),
                  ),
                if (local != null)
                  Text(
                    local!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () {
                final bad =
                    !moneyPattern.hasMatch(sale.text.trim()) ||
                    (cost.text.trim().isNotEmpty &&
                        !moneyPattern.hasMatch(cost.text.trim())) ||
                    (min.text.trim().isNotEmpty &&
                        !quantityPattern.hasMatch(min.text.trim()));
                if (bad) {
                  set(() => local = 'Montant ou quantité invalide.');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final repo = ref.read(catalogRepositoryProvider);
    String? opt(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    await _run(() async {
      if (v == null) {
        await repo.addVariant(
          p.id,
          salePrice: sale.text.trim(),
          name: name.text,
          costPrice: opt(cost),
          sku: sku.text,
          barcode: barcode.text,
          minStock: opt(min),
        );
      } else {
        await repo.updateVariant(
          v.id,
          version: v.version,
          name: name.text,
          salePrice: canPrice ? sale.text.trim() : null,
          costPrice: canPrice ? opt(cost) : null,
          minStock: opt(min),
          isActive: active,
        );
      }
    });
  }

  Future<void> _addBarcode(Variant v) async {
    final code = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ajouter un code-barres'),
        content: TextField(
          controller: code,
          decoration: const InputDecoration(labelText: 'Code-barres'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ajouter'),
          ),
        ],
      ),
    );
    if (ok != true || code.text.trim().isEmpty) return;
    await _run(
      () => ref.read(catalogRepositoryProvider).addBarcode(v.id, code.text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final product = ref.watch(productProvider(widget.productId));
    final canEdit = profileOf(ref)?.can('products.edit') ?? false;
    final canCreate = profileOf(ref)?.can('products.create') ?? false;
    return AppShell(
      title: 'Produit',
      showBack: true,
      child: product.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(errorText(e))),
        data: (p) => ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            ListTile(
              title: Text(
                p.name,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: Text(
                '${p.unit.code} · ${p.trackStock ? 'stock suivi' : 'stock non suivi'}'
                '${p.isActive ? '' : ' · inactif'}',
              ),
              trailing: canEdit
                  ? IconButton(
                      tooltip: 'Modifier le produit',
                      icon: const Icon(Icons.edit),
                      onPressed: () => _editProduct(p),
                    )
                  : null,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(AppSpacing.sm),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const Divider(),
            for (final v in p.variants) ...[
              ListTile(
                title: Text(v.name ?? 'Variante unique'),
                subtitle: Text(
                  'SKU ${v.sku} · ${v.salePrice}'
                  '${v.barcodes.isEmpty ? '' : ' · ${v.barcodes.join(', ')}'}'
                  '${v.isActive ? '' : ' · inactive'}',
                ),
                trailing: canEdit
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Ajouter un code-barres',
                            icon: const Icon(Icons.qr_code),
                            onPressed: () => _addBarcode(v),
                          ),
                          IconButton(
                            tooltip: 'Modifier la variante',
                            icon: const Icon(Icons.edit),
                            onPressed: () => _editVariant(p, v),
                          ),
                        ],
                      )
                    : null,
              ),
              VariantSectorActions(product: p, variant: v),
            ],
            if (canCreate)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _editVariant(p, null),
                  icon: const Icon(Icons.add),
                  label: const Text('Ajouter une variante'),
                ),
              ),
            ProductSectorSection(
              product: p,
              onChanged: () {
                ref.invalidate(productProvider(widget.productId));
                ref.invalidate(productsProvider);
              },
            ),
          ],
        ),
      ),
    );
  }
}
