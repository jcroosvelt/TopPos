import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/offline/local_db_provider.dart';
import '../../../core/offline/outbox.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../offline/data/local_sales.dart';
import '../../offline/presentation/sync_controller.dart';
import '../../catalog/domain/catalog_models.dart';
import '../../customers/domain/customer_models.dart';
import '../../sectors/domain/sector_models.dart';
import '../../sectors/domain/sector_pricing.dart';
import '../data/sales_repository.dart';
import '../domain/sales_models.dart';

final salesRepositoryProvider = Provider<SalesRepository>(
  (ref) => SalesRepository(ref.watch(apiClientProvider)),
);

/// Caisse ouverte. En ligne : la réponse du serveur est mise en cache ; sans réseau :
/// la dernière caisse connue sert à vendre (l'ouverture, elle, exige le réseau).
final currentSessionProvider = FutureProvider.autoDispose<CashSession?>((
  ref,
) async {
  // Toutes les dépendances sont prises AVANT le premier `await` : après une pause,
  // le provider (autoDispose) peut déjà être libéré et `ref` ne serait plus utilisable.
  final repo = ref.watch(salesRepositoryProvider);
  final sync = ref.read(syncControllerProvider.notifier);
  final db = await ref.watch(localDbProvider.future);
  try {
    final s = await repo.currentSession();
    if (s == null) {
      await db.removeMeta('cashSession');
    } else {
      await db.setMeta('cashSession', {
        'id': s.id,
        'branchId': s.branchId,
        'status': s.status,
        'openingFloat': s.openingFloat,
      });
    }
    sync.markOnline();
    return s;
  } on ApiException catch (e) {
    if (!e.isNetwork) rethrow;
    sync.markOffline();
    final cached = await db.getMeta<Map<String, Object?>>('cashSession');
    if (cached == null) rethrow;
    return CashSession.fromJson(Map<String, dynamic>.from(cached));
  }
});

/// Moyens de paiement : serveur si joignable, sinon dernier cache de synchronisation.
final paymentMethodsProvider = FutureProvider.autoDispose<List<PaymentMethod>>((
  ref,
) async {
  final repo = ref.watch(salesRepositoryProvider);
  final dbFuture = ref.watch(localDbProvider.future);
  try {
    return await repo.paymentMethods();
  } on ApiException catch (e) {
    if (!e.isNetwork) rethrow;
    final db = await dbFuture;
    final list = [
      for (final r in await db.paymentMethodRows()) PaymentMethod.fromJson(r),
    ].where((m) => m.isActive).toList();
    if (list.isEmpty) rethrow;
    return list;
  }
});

final cashReportProvider = FutureProvider.autoDispose
    .family<CashReport, String>(
      (ref, id) => ref.watch(salesRepositoryProvider).report(id),
    );

/// Historique : ventes locales pas encore confirmées en tête, puis celles du serveur
/// (si le serveur est injoignable, seules les ventes locales sont listées).
final salesHistoryProvider = FutureProvider.autoDispose<List<SaleSummary>>((
  ref,
) async {
  ref.watch(
    syncControllerProvider.select(
      (s) => (s.counts.pending, s.counts.failed, s.counts.needsReview),
    ),
  );
  final repo = ref.watch(salesRepositoryProvider);
  final salesFuture = ref.watch(localSalesProvider.future);
  final local = await (await salesFuture).unsynced();
  try {
    final remote = await repo.sales();
    return [...local, ...remote];
  } on ApiException catch (e) {
    if (!e.isNetwork || local.isEmpty) rethrow;
    return local;
  }
});

/// Reçu : un reçu `local-…` vient de la base locale tant que la vente n'est pas
/// confirmée ; une fois synchronisée, c'est le reçu officiel du serveur.
final receiptProvider = FutureProvider.autoDispose.family<Receipt, String>((
  ref,
  id,
) async {
  ref.watch(
    syncControllerProvider.select(
      (s) => (s.counts.pending, s.counts.failed, s.counts.needsReview),
    ),
  );
  final repo = ref.watch(salesRepositoryProvider);
  if (LocalSales.isLocalId(id)) {
    final opId = LocalSales.opIdOf(id);
    final outboxFuture = ref.watch(outboxRepositoryProvider.future);
    final salesFuture = ref.watch(localSalesProvider.future);
    final op = await (await outboxFuture).get(opId);
    if (op != null && op.status == OpStatus.synced && op.saleId != null) {
      return repo.sale(op.saleId!);
    }
    final r = await (await salesFuture).receipt(opId);
    if (r == null) {
      throw const ApiException(
        statusCode: 404,
        code: 'not_found',
        message: 'Reçu introuvable.',
      );
    }
    return r;
  }
  return repo.sale(id);
});

/// Clé d'idempotence : 32 caractères hexadécimaux aléatoires (motif accepté : `[A-Za-z0-9._:-]{8,128}`).
String newIdempotencyKey() {
  final r = Random.secure();
  return List.generate(
    16,
    (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Panier de la vente en cours.
///
/// La clé d'idempotence naît avec le premier essai d'encaissement et ne change
/// que lorsque le contenu du panier change : un nouvel essai après une réponse
/// perdue renvoie la même clé, donc ne crée jamais de doublon.
class CartState {
  const CartState({this.lines = const [], this.idempotencyKey, this.customer});

  final List<CartLine> lines;
  final String? idempotencyKey;

  /// Client de la vente (tarif de gros, fidélité ou crédit) ; null = client de passage.
  final Customer? customer;

  int get subtotalCents => lines.fold(0, (a, l) => a + l.grossCents);
  int get discountCentsTotal => lines.fold(0, (a, l) => a + l.discountCents);
  int get taxCentsTotal => lines.fold(0, (a, l) => a + l.taxCentsValue);
  int get totalCents => subtotalCents - discountCentsTotal + taxCentsTotal;
  bool get isEmpty => lines.isEmpty;
}

class CartNotifier extends Notifier<CartState> {
  SectorData _sectors = SectorData.none;

  @override
  CartState build() => const CartState();

  /// Règles des extensions reçues à la synchronisation. La clé d'idempotence est conservée :
  /// le contenu de la vente n'a pas changé.
  void useSectors(SectorData data) {
    _sectors = data;
    if (state.isEmpty) return;
    state = CartState(
      lines: _reprice(state.lines, state.customer),
      idempotencyKey: state.idempotencyKey,
      customer: state.customer,
    );
  }

  /// Ajoute [quantity] unités de base (une par défaut), ou un conditionnement [unit].
  void add(
    Product product,
    Variant variant, {
    String quantity = '1',
    SaleUnit? unit,
  }) => _addLine(
    _line(
      product,
      variant,
      quantity: unit == null ? quantity : shortMilli(unit.factorMilli),
      unit: unit,
    ),
  );

  /// Ajoute une découpe ; mêmes dimensions déjà au panier : les pièces s'additionnent.
  void addCut(Product product, Variant variant, Cut cut) => _addLine(
    _line(product, variant, quantity: formatMilli(cutMilli(cut)!), cut: cut),
  );

  CartLine _line(
    Product product,
    Variant variant, {
    required String quantity,
    SaleUnit? unit,
    Cut? cut,
  }) => CartLine(
    variantId: variant.id,
    name: variant.name == null || variant.name!.isEmpty
        ? product.name
        : '${product.name} — ${variant.name}',
    unitPrice: variant.promoPrice ?? variant.salePrice,
    taxRate: product.taxRate,
    quantity: quantity,
    allowDecimal: product.unit.allowDecimal,
    wholesalePrice: variant.wholesalePrice,
    unit: unit,
    cut: cut,
  );

  void _addLine(CartLine added) {
    final i = state.lines.indexWhere((l) => l.key == added.key);
    if (i < 0) {
      _set([...state.lines, added]);
      return;
    }
    final cur = state.lines[i];
    final next = added.cut != null
        ? _recut(cur, cur.cut!.pieces + added.cut!.pieces)
        : cur.copyWith(
            quantity: shortMilli(cur.quantityMilli + added.quantityMilli),
          );
    _set([
      for (var k = 0; k < state.lines.length; k++)
        k == i ? next : state.lines[k],
    ]);
  }

  static CartLine _recut(CartLine l, int pieces) {
    final cut = l.cut!.withPieces(pieces);
    return l.withCut(cut, formatMilli(cutMilli(cut)!));
  }

  void _update(String key, CartLine Function(CartLine) f) => _set([
    for (final l in state.lines)
      if (l.key == key) f(l) else l,
  ]);

  /// Quantité en unités de base d'une ligne ordinaire.
  void setQuantity(String key, String quantity) =>
      _update(key, (l) => l.copyWith(quantity: quantity));

  /// Boutons + et − : une unité, un conditionnement ou une pièce coupée.
  void step(String key, int delta) {
    final l = state.lines.firstWhere((l) => l.key == key);
    final count = l.countMilli + delta * 1000;
    if (count <= 0) {
      remove(key);
    } else if (l.cut != null) {
      _update(key, (l) => _recut(l, count ~/ 1000));
    } else {
      final base = l.unit == null ? count : count ~/ 1000 * l.unit!.factorMilli;
      setQuantity(key, shortMilli(base));
    }
  }

  void toggleWholesale(String key) =>
      _update(key, (l) => l.copyWith(wholesale: !l.wholesale));

  /// Remise en pourcentage sur une ligne (null ou 0 = retirer la remise).
  void setDiscount(String key, String? percent) =>
      _update(key, (l) => l.withDiscount(percent));

  void remove(String key) => _set([
    for (final l in state.lines)
      if (l.key != key) l,
  ]);

  /// Client de la vente : son tarif s'applique aussitôt à tout le panier.
  void setCustomer(Customer? customer) => state = CartState(
    lines: _reprice(state.lines, customer),
    customer: customer,
  );

  /// Clé stable pour tous les essais d'une même vente.
  String keyForAttempt() {
    final key = state.idempotencyKey ?? newIdempotencyKey();
    if (state.idempotencyKey == null) {
      state = CartState(
        lines: state.lines,
        idempotencyKey: key,
        customer: state.customer,
      );
    }
    return key;
  }

  void clear() => state = const CartState();

  /// Met le panier courant de côté et repart sur une vente vide.
  void holdCurrent() {
    ref.read(heldCartsProvider.notifier).hold(state);
    state = const CartState();
  }

  /// Reprend un panier en attente ; le panier courant non vide est mis en attente à sa place.
  void resume(int index) {
    final current = state;
    final held = ref.read(heldCartsProvider.notifier).take(index);
    ref.read(heldCartsProvider.notifier).hold(current);
    state = CartState(
      lines: _reprice(held.lines, held.customer),
      customer: held.customer,
    );
  }

  // Tout changement de contenu invalide la clé : ce n'est plus la même vente.
  void _set(List<CartLine> lines) => state = CartState(
    lines: _reprice(lines, state.customer),
    customer: state.customer,
  );

  List<CartLine> _reprice(List<CartLine> lines, Customer? c) => repriceLines(
    lines,
    _sectors,
    wholesaleCustomer: c?.priceGroup == 'wholesale',
  );
}

/// Paniers mis en attente (en mémoire : perdus à la fermeture de l'application).
class HeldCart {
  const HeldCart({required this.lines, required this.heldAt, this.customer});

  final List<CartLine> lines;
  final Customer? customer;
  final DateTime heldAt;
}

class HeldCartsNotifier extends Notifier<List<HeldCart>> {
  @override
  List<HeldCart> build() => const [];

  void hold(CartState cart) {
    if (cart.isEmpty) return;
    state = [
      ...state,
      HeldCart(
        lines: cart.lines,
        customer: cart.customer,
        heldAt: DateTime.now(),
      ),
    ];
  }

  /// Retire et renvoie le panier à l'index donné.
  HeldCart take(int index) {
    final h = state[index];
    state = [
      for (var i = 0; i < state.length; i++)
        if (i != index) state[i],
    ];
    return h;
  }
}

final heldCartsProvider = NotifierProvider<HeldCartsNotifier, List<HeldCart>>(
  HeldCartsNotifier.new,
);

final cartProvider = NotifierProvider<CartNotifier, CartState>(
  CartNotifier.new,
);
