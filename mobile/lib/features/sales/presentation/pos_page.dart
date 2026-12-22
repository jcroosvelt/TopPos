import '../../../core/format/amount.dart';
import '../../customers/domain/customer_models.dart';
import '../../customers/presentation/customers_providers.dart';

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/shell/app_shell.dart';
import '../../../app/theme/app_theme.dart';
import '../../../app/theme/brand_colors.dart';
import '../../catalog/domain/catalog_models.dart';
import '../../catalog/presentation/catalog_providers.dart';
import '../../catalog/presentation/products_page.dart';
import '../../../core/offline/local_db_provider.dart';
import '../../../core/offline/sync_service.dart';
import '../../offline/presentation/sync_controller.dart';
import '../domain/money.dart';
import '../domain/sales_models.dart';
import '../../license/license_banner.dart';
import 'barcode_scanner_dialog.dart';
import 'sales_providers.dart';

class _PosQuery extends Notifier<String> {
  @override
  String build() => '';
  void set(String v) => state = v;
}

class _PosCategory extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? v) => state = v;
}

final _posQueryProvider = NotifierProvider<_PosQuery, String>(_PosQuery.new);
final _posCategoryProvider = NotifierProvider<_PosCategory, String?>(
  _PosCategory.new,
);

/// Catégories et articles viennent du cache local (rempli par la synchronisation) :
/// la caisse reste utilisable sans réseau. Si le cache est vide (premier lancement),
/// une synchronisation est tentée, puis l'API directe en dernier recours.
final _posCategoriesProvider = FutureProvider.autoDispose<List<Category>>((
  ref,
) async {
  ref.watch(syncControllerProvider.select((s) => s.revision));
  final db = await ref.watch(localDbProvider.future);
  final rows = await db.categoryRows();
  if (rows.isEmpty) return const [];
  return [
    for (final c in rows)
      if (c['isActive'] != false) Category.fromJson(c),
  ];
});

/// Stock local indicatif par variante (hors ligne : dernier état connu − ventes locales).
final _posBalancesProvider = FutureProvider.autoDispose<Map<String, String>>((
  ref,
) async {
  ref.watch(syncControllerProvider.select((s) => s.revision));
  final dbFuture = ref.watch(localDbProvider.future);
  return (await dbFuture).balanceMap();
});

final _posProductsProvider = FutureProvider.autoDispose<List<Product>>((
  ref,
) async {
  ref.watch(syncControllerProvider.select((s) => s.revision));
  final dbFuture = ref.watch(localDbProvider.future);
  final sync = ref.read(syncControllerProvider.notifier);
  final catalog = ref.watch(catalogRepositoryProvider);
  final query = ref.watch(_posQueryProvider).toLowerCase();
  final category = ref.watch(_posCategoryProvider);
  final db = await dbFuture;
  var rows = await db.productRows();
  if (rows.isEmpty) {
    await sync.syncNow();
    rows = await db.productRows();
  }
  if (rows.isEmpty) {
    // Jamais synchronisé : API directe (lève l'erreur réseau lisible si hors ligne).
    final list = await catalog.products(query: query, categoryId: category);
    return [
      for (final p in list)
        if (p.isActive) p,
    ];
  }
  final out = <Product>[];
  for (final r in rows) {
    if (r['isActive'] == false) continue;
    if (category != null && r['categoryId'] != category) continue;
    final variants = [
      for (final v in (r['variants'] as List<dynamic>))
        if ((v as Map<String, dynamic>)['isActive'] != false) v,
    ];
    if (variants.isEmpty) continue;
    final p = Product.fromJson({...r, 'variants': variants});
    if (query.isNotEmpty && !_matches(p, query)) continue;
    out.add(p);
  }
  out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return out;
});

bool _matches(Product p, String q) =>
    p.name.toLowerCase().contains(q) ||
    p.variants.any(
      (v) =>
          v.sku.toLowerCase().contains(q) ||
          (v.name ?? '').toLowerCase().contains(q) ||
          v.barcodes.any((b) => b.toLowerCase().contains(q)),
    );

/// Écran de caisse : catalogue en grille, panier « commande en cours », encaissement.
class PosPage extends ConsumerStatefulWidget {
  const PosPage({super.key});

  @override
  ConsumerState<PosPage> createState() => _PosPageState();
}

class _PosPageState extends ConsumerState<PosPage> {
  final _search = TextEditingController();
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 300),
      () => ref.read(_posQueryProvider.notifier).set(v.trim()),
    );
  }

  /// Entrée / scan : un article exact est ajouté directement.
  Future<void> _submit(String v) async {
    _debounce?.cancel();
    final q = v.trim();
    ref.read(_posQueryProvider.notifier).set(q);
    if (q.isEmpty) return;
    try {
      final found = await ref.read(_posProductsProvider.future);
      if (!mounted) return;
      if (found.length == 1 && found.first.variants.length == 1) {
        ref
            .read(cartProvider.notifier)
            .add(found.first, found.first.variants.first);
        _search.clear();
        ref.read(_posQueryProvider.notifier).set('');
      }
    } catch (_) {
      // l'erreur est affichée par la grille
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(currentSessionProvider);
    final wide = isWide(context);
    return AppShell(
      title: 'Vente',
      showBack: true,
      child: session.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text(errorText(e))),
        data: (s) {
          if (s == null) return const _NoSession();
          final catalog = _Catalog(
            search: _search,
            onChanged: _onChanged,
            onSubmit: _submit,
          );
          if (wide) {
            return Row(
              children: [
                Expanded(child: catalog),
                const VerticalDivider(width: 1),
                const SizedBox(width: 400, child: CartPanel()),
              ],
            );
          }
          return Column(
            children: [
              Expanded(child: catalog),
              const _CartBar(),
            ],
          );
        },
      ),
    );
  }
}

class _NoSession extends StatelessWidget {
  const _NoSession();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 40, color: BrandColors.blue),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Aucune caisse ouverte',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.xs),
              const Text('Ouvrez votre caisse pour commencer à vendre.'),
              const SizedBox(height: AppSpacing.md),
              FilledButton(
                onPressed: () => context.push('/cash'),
                child: const Text('Ouvrir la caisse'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Catalog extends ConsumerWidget {
  const _Catalog({
    required this.search,
    required this.onChanged,
    required this.onSubmit,
  });

  final TextEditingController search;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final products = ref.watch(_posProductsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.sm,
          ),
          child: TextField(
            controller: search,
            textInputAction: TextInputAction.search,
            onChanged: onChanged,
            onSubmitted: onSubmit,
            decoration: InputDecoration(
              hintText: 'Rechercher ou scanner un code-barres',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                tooltip: 'Scanner avec la caméra',
                icon: const Icon(Icons.qr_code_scanner),
                onPressed: () async {
                  final code = await scanBarcode(context);
                  if (code == null) return;
                  search.text = code;
                  onSubmit(code);
                },
              ),
            ),
          ),
        ),
        const _CategoryChips(),
        Expanded(
          child: products.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(errorText(e)),
                  const SizedBox(height: AppSpacing.sm),
                  FilledButton(
                    onPressed: () => ref.invalidate(_posProductsProvider),
                    child: const Text('Réessayer'),
                  ),
                ],
              ),
            ),
            data: (list) {
              final tiles = [
                for (final p in list)
                  for (final v in p.variants) (p, v),
              ];
              if (tiles.isEmpty) {
                return const Center(child: Text('Aucun article trouvé.'));
              }
              return GridView.builder(
                padding: const EdgeInsets.all(AppSpacing.md),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 200,
                  mainAxisExtent: 196,
                  mainAxisSpacing: AppSpacing.md,
                  crossAxisSpacing: AppSpacing.md,
                ),
                itemCount: tiles.length,
                itemBuilder: (_, i) =>
                    _ProductTile(product: tiles[i].$1, variant: tiles[i].$2),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CategoryChips extends ConsumerWidget {
  const _CategoryChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cats = ref.watch(_posCategoriesProvider).asData?.value ?? const [];
    if (cats.isEmpty) return const SizedBox.shrink();
    final selected = ref.watch(_posCategoryProvider);
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        children: [
          _chip(ref, 'Tout', null, selected == null),
          for (final c in cats) _chip(ref, c.name, c.id, selected == c.id),
        ],
      ),
    );
  }

  Widget _chip(WidgetRef ref, String label, String? id, bool on) => Padding(
    padding: const EdgeInsets.only(right: AppSpacing.sm),
    child: ChoiceChip(
      label: Text(label),
      selected: on,
      showCheckmark: false,
      selectedColor: BrandColors.blue,
      labelStyle: TextStyle(color: on ? Colors.white : const Color(0xFF1F2937)),
      onSelected: (_) => ref.read(_posCategoryProvider.notifier).set(id),
    ),
  );
}

const _tints = [
  (Color(0xFFE6EDF8), Color(0xFF00347C)),
  (Color(0xFFFFE9DC), Color(0xFF9A3A00)),
  (Color(0xFFE3F4E8), Color(0xFF1B6A35)),
  (Color(0xFFEDE7F8), Color(0xFF4B2E8A)),
  (Color(0xFFDFF3F3), Color(0xFF0F6B6B)),
  (Color(0xFFFFF3D6), Color(0xFF7A5200)),
];

class _ProductTile extends ConsumerWidget {
  const _ProductTile({required this.product, required this.variant});

  final Product product;
  final Variant variant;

  /// Stock indicatif (cache local) ; rien si l'article n'est pas suivi ou inconnu.
  String? _stockLabel(WidgetRef ref) {
    if (!product.trackStock) return null;
    final q = ref.watch(_posBalancesProvider).asData?.value[variant.id];
    return q == null
        ? null
        : 'Stock ≈ ${q.replaceFirst(RegExp(r'\.?0+$'), '')}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = variant.name == null || variant.name!.isEmpty
        ? product.name
        : '${product.name} — ${variant.name}';
    final (bg, fg) = _tints[product.name.hashCode.abs() % _tints.length];
    final price = variant.promoPrice ?? variant.salePrice;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => ref.read(cartProvider.notifier).add(product, variant),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE3E7EE)),
          ),
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 84,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Text(
                  name.characters.first.toUpperCase(),
                  style: TextStyle(
                    fontSize: 36,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                _stockLabel(ref) ?? variant.sku,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const Spacer(),
              Row(
                children: [
                  Text(
                    formatCents((parseScaled(price, 4) ?? 0) ~/ 100),
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: BrandColors.blue,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: BrandColors.blue,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.add, color: Colors.white, size: 20),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Barre de panier sur téléphone : ouvre la commande en cours.
class _CartBar extends ConsumerWidget {
  const _CartBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);
    final count = cart.lines.length;
    return Material(
      elevation: 8,
      color: Colors.white,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) => SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.85,
                child: const CartPanel(inSheet: true),
              ),
            ),
            icon: const Icon(Icons.shopping_cart_outlined),
            label: Text(
              count == 0
                  ? 'Panier vide'
                  : 'Panier ($count) · ${formatCents(cart.totalCents)}',
            ),
          ),
        ),
      ),
    );
  }
}

/// « Commande en cours » : lignes, résumé et bouton d'encaissement.
class CartPanel extends ConsumerWidget {
  const CartPanel({this.inSheet = false, super.key});

  final bool inSheet;

  Future<void> _pickHeld(BuildContext context, WidgetRef ref) async {
    final held = ref.read(heldCartsProvider);
    final index = await showModalBottomSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (var i = 0; i < held.length; i++)
              ListTile(
                leading: const Icon(Icons.pause_circle_outline),
                title: Text(
                  '${held[i].lines.length} article(s) · '
                  '${held[i].lines.first.name}',
                ),
                subtitle: Text(
                  'Mis en attente à '
                  '${held[i].heldAt.hour.toString().padLeft(2, '0')}:'
                  '${held[i].heldAt.minute.toString().padLeft(2, '0')}',
                ),
                onTap: () => Navigator.pop(ctx, i),
              ),
          ],
        ),
      ),
    );
    if (index != null) ref.read(cartProvider.notifier).resume(index);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);
    final notifier = ref.read(cartProvider.notifier);
    final licenseLocked = saleLockedByLicense(ref);
    final canSell =
        (profileOf(ref)?.can('sales.create') ?? false) && !licenseLocked;
    return Container(
      color: Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Commande en cours',
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  tooltip: 'Mettre en attente',
                  onPressed: cart.isEmpty ? null : notifier.holdCurrent,
                  icon: const Icon(Icons.pause_circle_outline),
                ),
                Builder(
                  builder: (context) {
                    final held = ref.watch(heldCartsProvider);
                    if (held.isEmpty) return const SizedBox.shrink();
                    return TextButton(
                      onPressed: () => _pickHeld(context, ref),
                      child: Text('Attente (${held.length})'),
                    );
                  },
                ),
                TextButton(
                  onPressed: cart.isEmpty ? null : notifier.clear,
                  child: const Text('Vider'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: cart.isEmpty
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.shopping_basket_outlined,
                          size: 40,
                          color: Color(0xFF9AA3B2),
                        ),
                        SizedBox(height: AppSpacing.sm),
                        Text('Panier vide'),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    itemCount: cart.lines.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppSpacing.md),
                    itemBuilder: (_, i) => _CartTile(
                      line: cart.lines[i],
                      canDiscount:
                          profileOf(ref)?.can('sales.discount') ?? false,
                    ),
                  ),
          ),
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: const BoxDecoration(
              color: Color(0xFFF7F8FA),
              border: Border(top: BorderSide(color: Color(0xFFE3E7EE))),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _sum('Sous-total', formatCents(cart.subtotalCents)),
                if (cart.discountCentsTotal > 0)
                  _sum('Remises', '-${formatCents(cart.discountCentsTotal)}'),
                _sum('Taxes (estimation)', formatCents(cart.taxCentsTotal)),
                const Divider(),
                _sum(
                  'Total',
                  formatCents(cart.totalCents),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: AppSpacing.md),
                if (licenseLocked)
                  const Padding(
                    padding: EdgeInsets.only(bottom: AppSpacing.sm),
                    child: Text(
                      "Licence : encaissement suspendu. Connectez l'appareil à Internet ou contactez votre revendeur TopPos.",
                      key: Key('license-locked'),
                      style: TextStyle(color: Color(0xFFB3261E)),
                    ),
                  ),
                FilledButton.icon(
                  key: const Key('pay-button'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                    backgroundColor: BrandColors.blue,
                  ),
                  onPressed: cart.isEmpty || !canSell
                      ? null
                      : () => _pay(context, ref),
                  icon: const Icon(Icons.arrow_forward),
                  iconAlignment: IconAlignment.end,
                  label: Text('Encaisser ${formatCents(cart.totalCents)}'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sum(String a, String b, {TextStyle? style}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(a, style: style),
        Text(b, style: style),
      ],
    ),
  );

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
    if (inSheet) Navigator.pop(context);
    unawaited(context.push('/sales/${receipt.id}'));
  }
}

class _CartTile extends ConsumerWidget {
  const _CartTile({required this.line, this.canDiscount = false});

  final CartLine line;

  /// Droit `sales.discount` : sans lui, le bouton n'est pas proposé (le serveur refuse de toute façon).
  final bool canDiscount;

  Future<void> _askDiscount(BuildContext context, CartNotifier notifier) async {
    final c = TextEditingController(text: line.discountPercent ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remise sur la ligne (%)'),
        content: TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Pourcentage (0 à 100)'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              final v = parseInput(c.text.isEmpty ? '0' : c.text);
              final n = v == null ? null : parseScaled(v, 4);
              if (n == null || n > 1000000) return;
              Navigator.pop(ctx, n == 0 ? '' : v);
            },
            child: const Text('Appliquer'),
          ),
        ],
      ),
    );
    if (result == null) return;
    notifier.setDiscount(line.variantId, result.isEmpty ? null : result);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(cartProvider.notifier);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                line.name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                '${line.effectivePrice} × ${line.quantity}'
                '${line.wholesale ? ' (gros)' : ''}'
                '${line.discountPercent != null ? ' · remise ${line.discountPercent} %' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Row(
                children: [
                  _stepBtn(Icons.remove, 'Moins', () => _step(notifier, -1000)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      line.quantity,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  _stepBtn(Icons.add, 'Plus', () => _step(notifier, 1000)),
                  if (canDiscount)
                    IconButton(
                      tooltip: 'Remise',
                      isSelected: line.discountPercent != null,
                      icon: const Icon(Icons.percent),
                      onPressed: () => _askDiscount(context, notifier),
                    ),
                  if (line.wholesalePrice != null)
                    IconButton(
                      tooltip: 'Prix de gros',
                      isSelected: line.wholesale,
                      icon: const Icon(Icons.sell_outlined),
                      onPressed: () => notifier.toggleWholesale(line.variantId),
                    ),
                ],
              ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              formatCents(line.totalCents),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            IconButton(
              tooltip: 'Retirer',
              icon: const Icon(Icons.delete_outline, color: BrandColors.error),
              onPressed: () => notifier.remove(line.variantId),
            ),
          ],
        ),
      ],
    );
  }

  Widget _stepBtn(IconData icon, String tip, VoidCallback onTap) => SizedBox(
    width: 40,
    height: 40,
    child: IconButton.outlined(
      tooltip: tip,
      iconSize: 18,
      icon: Icon(icon),
      onPressed: onTap,
    ),
  );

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

  /// Vente à crédit : le solde non encaissé devient une créance sur [_customer].
  bool _credit = false;
  Customer? _customer;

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
    // En vente à crédit, une ligne vide vaut « rien encaissé avec ce moyen ».
    final used = [
      for (final r in _rows)
        if (!(_credit && r.controller.text.trim().isEmpty)) r,
    ];
    final cents = [for (final r in used) _cents(r)];
    if (cents.contains(null) || cents.any((c) => c == 0)) {
      setState(() => _error = 'Montant invalide (2 décimales maximum).');
      return;
    }
    final tendered = cents.fold<int>(0, (a, c) => a + c!);
    if (tendered < cart.totalCents) {
      if (!_credit) {
        setState(() => _error = 'Le montant encaissé est insuffisant.');
        return;
      }
      final c = _customer;
      if (c == null) {
        setState(() => _error = 'Choisissez le client à créditer.');
        return;
      }
      final available = parseScaled(c.availableCredit, 2) ?? 0;
      if (cart.totalCents - tendered > available) {
        setState(
          () => _error =
              'Limite de crédit dépassée (disponible : ${showAmount(c.availableCredit)}).',
        );
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final key = ref.read(cartProvider.notifier).keyForAttempt();
      final profile = profileOf(ref)!;
      final session = await ref.read(currentSessionProvider.future);
      final receipt = await (await ref.read(localSalesProvider.future)).create(
        opId: key,
        identity: SyncIdentity(
          tenantId: profile.tenantId,
          userId: profile.userId,
          branchId: profile.branchId ?? session?.branchId,
        ),
        cashierName: profile.fullName,
        branchId: session?.branchId,
        lines: cart.lines,
        payments: [
          for (var i = 0; i < used.length; i++)
            (methodId: used[i].methodId, amount: formatCents(cents[i]!)),
        ],
        methodNames: {for (final m in widget.methods) m.id: m.name},
        customerId: _credit ? _customer?.id : null,
        customerName: _credit ? _customer?.name : null,
        onCredit: _credit,
      );
      final sync = ref.read(syncControllerProvider.notifier);
      unawaited(sync.refreshCounts());
      // La vente est déjà enregistrée localement : on laisse quelques secondes au
      // réseau pour la confirmer, sans jamais bloquer le caissier au-delà.
      try {
        await sync.syncNow().timeout(const Duration(seconds: 5));
      } on TimeoutException {
        // La synchronisation continue en arrière-plan.
      }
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

  Widget _creditSection() {
    final customers = ref.watch(activeCustomersProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Vente à crédit'),
          subtitle: const Text('Le reste devient une créance sur le client'),
          value: _credit,
          onChanged: _busy
              ? null
              : (v) => setState(() {
                  _credit = v;
                  // À crédit : on saisit ce qui est encaissé maintenant (souvent rien).
                  _rows.first.controller.text = v
                      ? ''
                      : formatCents(ref.read(cartProvider).totalCents);
                }),
        ),
        if (_credit)
          customers.when(
            loading: () => const LinearProgressIndicator(),
            error: (e, _) => const Text(
              'Liste des clients indisponible (hors ligne ?) : '
              'la vente à crédit exige une connexion.',
            ),
            data: (list) => DropdownButtonFormField<String>(
              initialValue: _customer?.id,
              isExpanded: true,
              hint: const Text('Client'),
              items: [
                for (final c in list)
                  DropdownMenuItem(
                    value: c.id,
                    child: Text(
                      '${c.name} · dispo ${showAmount(c.availableCredit)}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (id) => setState(
                () => _customer = list.firstWhere((c) => c.id == id),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cart = ref.watch(cartProvider);
    final cents = [for (final r in _rows) _cents(r) ?? 0];
    final tendered = cents.fold<int>(0, (a, c) => a + c);
    final diff = tendered - cart.totalCents;
    final canCredit = profileOf(ref)?.can('sales.credit') ?? false;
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
              if (canCredit) _creditSection(),
              const SizedBox(height: AppSpacing.sm),
              Text(
                diff >= 0
                    ? 'Monnaie à rendre : ${formatCents(diff)}'
                    : _credit
                    ? 'À crédit : ${formatCents(-diff)}'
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
