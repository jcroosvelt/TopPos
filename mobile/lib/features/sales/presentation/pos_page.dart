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
import '../../sectors/domain/scan_resolver.dart';
import '../../sectors/domain/sector_models.dart';
import '../../sectors/domain/sector_pricing.dart';
import '../../sectors/presentation/cut_dialog.dart';
import '../../sectors/presentation/sector_providers.dart';
import 'barcode_scanner_dialog.dart';
import 'payment_dialog.dart';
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

class _PosAisle extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? v) => state = v;
}

final _posAisleProvider = NotifierProvider<_PosAisle, String?>(_PosAisle.new);

final _posProductsProvider = FutureProvider.autoDispose<List<Product>>((
  ref,
) async {
  final allFuture = ref.watch(localCatalogProvider.future);
  final sectorsFuture = ref.watch(sectorDataProvider.future);
  final catalog = ref.watch(catalogRepositoryProvider);
  final query = ref.watch(_posQueryProvider).toLowerCase();
  final category = ref.watch(_posCategoryProvider);
  final aisleId = ref.watch(_posAisleProvider);
  final all = await allFuture;
  if (all.isEmpty) {
    // Jamais synchronisé : API directe (lève l'erreur réseau lisible si hors ligne).
    final list = await catalog.products(query: query, categoryId: category);
    return [
      for (final p in list)
        if (p.isActive) p,
    ];
  }
  Set<String>? aisle;
  for (final a in (await sectorsFuture).aisles) {
    if (a.id == aisleId) aisle = a.productIds;
  }
  return [
    for (final p in all)
      if ((category == null || p.categoryId == category) &&
          (aisle == null || aisle.contains(p.id)) &&
          (query.isEmpty || productMatches(p, query)))
        p,
  ];
});

/// Touche sur une tuile : article ordinaire ajouté aussitôt ; à la dimension ou en
/// conditionnement, le caissier précise ce qu'il vend.
Future<void> addToCart(
  BuildContext context,
  WidgetRef ref,
  Product product,
  Variant variant,
) async {
  final cart = ref.read(cartProvider.notifier);
  final sectors = await ref.read(sectorDataProvider.future);
  if (!context.mounted) return;
  if (product.measureKind != null && sectors.has(Sector.hardware)) {
    final cut = await askCut(context, product);
    if (cut != null) cart.addCut(product, variant, cut);
    return;
  }
  final units = sectors.units[variant.id] ?? const <SaleUnit>[];
  if (units.isEmpty) {
    cart.add(product, variant);
    return;
  }
  // `unit: null` = à l'unité ; retour null = annulé.
  final picked = await showDialog<({SaleUnit? unit})>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(variantLabel(product, variant)),
      children: [
        ListTile(
          title: Text("À l'unité (${product.unit.code})"),
          trailing: Text(showAmount(variant.promoPrice ?? variant.salePrice)),
          onTap: () => Navigator.pop(ctx, (unit: null)),
        ),
        for (final u in units)
          ListTile(
            title: Text(u.name),
            subtitle: Text('${shortQty(u.factor)} ${product.unit.code}'),
            trailing: u.salePrice == null
                ? null
                : Text(showAmount(u.salePrice!)),
            onTap: () => Navigator.pop(ctx, (unit: u)),
          ),
      ],
    ),
  );
  if (picked != null) cart.add(product, variant, unit: picked.unit);
}

/// Écran de caisse : catalogue en grille, panier « commande en cours », encaissement.
class PosPage extends ConsumerStatefulWidget {
  const PosPage({super.key});

  @override
  ConsumerState<PosPage> createState() => _PosPageState();
}

class _PosPageState extends ConsumerState<PosPage> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 300),
      () => ref.read(_posQueryProvider.notifier).set(v.trim()),
    );
  }

  @override
  void initState() {
    super.initState();
    // Les règles des extensions suivent chaque synchronisation. Différé : un provider ne
    // se modifie pas pendant la construction d'un écran.
    ref.listenManual(sectorDataProvider, (_, next) {
      final data = next.asData?.value;
      if (data == null) return;
      Future.microtask(() {
        if (mounted) ref.read(cartProvider.notifier).useSectors(data);
      });
    }, fireImmediately: true);
  }

  /// Ajoute l'article correspondant au code ; message à afficher, ou null si code inconnu.
  Future<({String text, bool added})?> _addCode(String code) async {
    final products = await ref.read(localCatalogProvider.future);
    final sectors = await ref.read(sectorDataProvider.future);
    if (!mounted) return null;
    switch (resolveScan(code, products, sectors)) {
      case ScanHit(
        :final product,
        :final variant,
        :final quantity,
        :final unit,
      ):
        if (product.measureKind != null && sectors.has(Sector.hardware)) {
          await addToCart(context, ref, product, variant);
        } else {
          ref
              .read(cartProvider.notifier)
              .add(product, variant, quantity: quantity ?? '1', unit: unit);
        }
        final name = variantLabel(product, variant);
        final what = quantity != null
            ? '$name · $quantity ${product.unit.code}'
            : unit == null
            ? name
            : '$name · ${unit.name}';
        return (text: what, added: true);
      case ScanProblem(:final message):
        return (text: message, added: false);
      case null:
        return null;
    }
  }

  void _resetSearch() {
    _search.clear();
    ref.read(_posQueryProvider.notifier).set('');
  }

  /// Entrée / scan : un code exact, sinon un résultat unique, est ajouté directement.
  Future<void> _submit(String v) async {
    _debounce?.cancel();
    final q = v.trim();
    if (q.isEmpty) return;
    // Scan rapide : le champ reste prêt pour l'article suivant.
    if (hasSector(ref, Sector.supermarket)) _focus.requestFocus();
    try {
      final result = await _addCode(q);
      if (!mounted) return;
      if (result != null) {
        _resetSearch();
        if (!result.added) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(result.text)));
        }
        return;
      }
      ref.read(_posQueryProvider.notifier).set(q);
      final found = await ref.read(_posProductsProvider.future);
      if (!mounted) return;
      if (found.length == 1 && found.first.variants.length == 1) {
        await addToCart(context, ref, found.first, found.first.variants.first);
        if (mounted) _resetSearch();
      }
    } catch (_) {
      // l'erreur est affichée par la grille
    }
  }

  /// Caméra : un article, ou en continu avec l'extension supermarché.
  Future<void> _scan() async {
    if (hasSector(ref, Sector.supermarket)) {
      await scanContinuously(
        context,
        (code) async => (await _addCode(code))?.text ?? 'Code inconnu : $code',
      );
      return;
    }
    final code = await scanBarcode(context);
    if (code == null) return;
    _search.text = code;
    await _submit(code);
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
            focus: _focus,
            onScan: _scan,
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
    required this.focus,
    required this.onScan,
    required this.onChanged,
    required this.onSubmit,
  });

  final TextEditingController search;
  final FocusNode focus;
  final VoidCallback onScan;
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
            focusNode: focus,
            textInputAction: TextInputAction.search,
            onChanged: onChanged,
            onSubmitted: onSubmit,
            decoration: InputDecoration(
              hintText: 'Rechercher ou scanner un code-barres',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(
                tooltip: 'Scanner avec la caméra',
                icon: const Icon(Icons.qr_code_scanner),
                onPressed: onScan,
              ),
            ),
          ),
        ),
        const _CategoryChips(),
        const _AisleChips(),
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

/// Rayons de la succursale (extension supermarché) ; absents = rien d'affiché.
class _AisleChips extends ConsumerWidget {
  const _AisleChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final aisles =
        ref.watch(sectorDataProvider).asData?.value.aisles ?? const [];
    if (aisles.isEmpty) return const SizedBox.shrink();
    final selected = ref.watch(_posAisleProvider);
    return SizedBox(
      height: 48,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        children: [
          for (final a in aisles)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: FilterChip(
                avatar: const Icon(Icons.shelves, size: 18),
                label: Text('${a.code} · ${a.name}'),
                selected: selected == a.id,
                showCheckmark: false,
                onSelected: (on) =>
                    ref.read(_posAisleProvider.notifier).set(on ? a.id : null),
              ),
            ),
        ],
      ),
    );
  }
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
    final name = variantLabel(product, variant);
    final (bg, fg) = _tints[product.name.hashCode.abs() % _tints.length];
    final price = variant.promoPrice ?? variant.salePrice;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => addToCart(context, ref, product, variant),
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
          const _CartCustomer(),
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
    final receipt = await showDialog<Object?>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PaymentDialog(
        methods: methods,
        totalOf: (ref) => ref.watch(cartProvider).totalCents,
        initialCustomer: ref.read(cartProvider).customer,
        onCustomer: ref.read(cartProvider.notifier).setCustomer,
        submit: (choice) => _record(ref, methods, choice),
      ),
    );
    if (receipt == null || !context.mounted) return;
    ref.read(cartProvider.notifier).clear();
    ref.invalidate(salesHistoryProvider);
    if (inSheet) Navigator.pop(context);
    unawaited(context.push('/sales/${(receipt as Receipt).id}'));
  }

  Future<Receipt> _record(
    WidgetRef ref,
    List<PaymentMethod> methods,
    PaymentChoice choice,
  ) async {
    final cart = ref.read(cartProvider);
    final customer = choice.customer ?? cart.customer;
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
      payments: choice.payments,
      methodNames: {for (final m in methods) m.id: m.name},
      customerId: customer?.id,
      customerName: customer?.name,
      onCredit: choice.onCredit,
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
    return receipt;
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
    notifier.setDiscount(line.key, result.isEmpty ? null : result);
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
                '${_priceText()}'
                '${line.wholesale || line.priceRule == 'wholesale' ? ' (gros)' : ''}'
                '${line.priceRule == 'tier' ? ' (prix par quantité)' : ''}'
                '${line.discountPercent != null ? ' · remise ${line.discountPercent} %' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Row(
                children: [
                  _stepBtn(
                    Icons.remove,
                    'Moins',
                    () => notifier.step(line.key, -1),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      shortMilli(line.countMilli),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  _stepBtn(Icons.add, 'Plus', () => notifier.step(line.key, 1)),
                  if (canDiscount)
                    IconButton(
                      tooltip: 'Remise',
                      isSelected: line.discountPercent != null,
                      icon: const Icon(Icons.percent),
                      onPressed: () => _askDiscount(context, notifier),
                    ),
                  if (line.wholesalePrice != null &&
                      line.unit?.salePrice == null)
                    IconButton(
                      tooltip: 'Prix de gros',
                      isSelected: line.wholesale,
                      icon: const Icon(Icons.sell_outlined),
                      onPressed: () => notifier.toggleWholesale(line.key),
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
              onPressed: () => notifier.remove(line.key),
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

  String _priceText() {
    if (line.unit != null) {
      return '${showPrice(line.packPrice!)} × ${line.detail}';
    }
    final base = '${showPrice(line.effectivePrice)} × ${line.quantity}';
    return line.cut == null ? base : '${line.detail} = $base';
  }
}

/// Client rattaché à la vente (tarif de gros, points de fidélité). Masqué si ni l'extension
/// grossiste ni la fidélité ne sont actives : la caisse standard reste inchangée.
class _CartCustomer extends ConsumerWidget {
  const _CartCustomer();

  Future<void> _pick(BuildContext context, WidgetRef ref) async {
    final picked = await showDialog<Customer>(
      context: context,
      builder: (_) => const _CustomerPicker(),
    );
    if (picked != null) ref.read(cartProvider.notifier).setCustomer(picked);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final customer = ref.watch(cartProvider.select((c) => c.customer));
    final offered =
        (hasSector(ref, Sector.wholesale) || hasSector(ref, 'loyalty')) &&
        (profileOf(ref)?.can('customers.view') ?? false);
    if (customer == null && !offered) return const SizedBox.shrink();
    return ListTile(
      key: const Key('cart-customer'),
      dense: true,
      leading: const Icon(Icons.person_outline),
      title: Text(customer?.name ?? 'Client de passage'),
      subtitle: customer?.priceGroup == 'wholesale'
          ? const Text('Tarif de gros')
          : null,
      trailing: customer == null
          ? const Text('Choisir')
          : IconButton(
              tooltip: 'Retirer le client',
              icon: const Icon(Icons.close),
              onPressed: () =>
                  ref.read(cartProvider.notifier).setCustomer(null),
            ),
      onTap: offered ? () => _pick(context, ref) : null,
    );
  }
}

class _CustomerPicker extends ConsumerStatefulWidget {
  const _CustomerPicker();

  @override
  ConsumerState<_CustomerPicker> createState() => _CustomerPickerState();
}

class _CustomerPickerState extends ConsumerState<_CustomerPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final customers = ref.watch(activeCustomersProvider);
    return AlertDialog(
      title: const Text('Client de la vente'),
      content: SizedBox(
        width: 420,
        height: 420,
        child: customers.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Text(errorText(e)),
          data: (list) {
            final shown = [
              for (final c in list)
                if (c.name.toLowerCase().contains(_q) ||
                    (c.phone ?? '').contains(_q))
                  c,
            ];
            return Column(
              children: [
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    labelText: 'Nom ou téléphone',
                  ),
                  onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, i) => ListTile(
                      title: Text(shown[i].name),
                      subtitle: Text(
                        [
                          ?shown[i].phone,
                          if (shown[i].priceGroup == 'wholesale')
                            'Tarif de gros',
                        ].join(' · '),
                      ),
                      onTap: () => Navigator.pop(context, shown[i]),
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
      ],
    );
  }
}
