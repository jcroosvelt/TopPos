import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/presentation/auth_controller.dart';
import '../../catalog/domain/catalog_models.dart';
import '../data/sales_repository.dart';
import '../domain/money.dart';
import '../domain/sales_models.dart';

final salesRepositoryProvider = Provider<SalesRepository>(
  (ref) => SalesRepository(ref.watch(apiClientProvider)),
);

final currentSessionProvider = FutureProvider.autoDispose<CashSession?>(
  (ref) => ref.watch(salesRepositoryProvider).currentSession(),
);

final paymentMethodsProvider = FutureProvider.autoDispose<List<PaymentMethod>>(
  (ref) => ref.watch(salesRepositoryProvider).paymentMethods(),
);

final cashReportProvider = FutureProvider.autoDispose
    .family<CashReport, String>(
      (ref, id) => ref.watch(salesRepositoryProvider).report(id),
    );

final salesHistoryProvider = FutureProvider.autoDispose<List<SaleSummary>>(
  (ref) => ref.watch(salesRepositoryProvider).sales(),
);

final receiptProvider = FutureProvider.autoDispose.family<Receipt, String>(
  (ref, id) => ref.watch(salesRepositoryProvider).sale(id),
);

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
  const CartState({this.lines = const [], this.idempotencyKey});

  final List<CartLine> lines;
  final String? idempotencyKey;

  int get subtotalCents => lines.fold(0, (a, l) => a + l.grossCents);
  int get taxCentsTotal => lines.fold(0, (a, l) => a + l.taxCentsValue);
  int get totalCents => subtotalCents + taxCentsTotal;
  bool get isEmpty => lines.isEmpty;
}

class CartNotifier extends Notifier<CartState> {
  @override
  CartState build() => const CartState();

  void add(Product product, Variant variant) {
    final i = state.lines.indexWhere((l) => l.variantId == variant.id);
    if (i >= 0) {
      final cur = parseScaled(state.lines[i].quantity, 3) ?? 0;
      setQuantity(variant.id, _fmtQty(cur + 1000));
      return;
    }
    final name = variant.name == null || variant.name!.isEmpty
        ? product.name
        : '${product.name} — ${variant.name}';
    _set([
      ...state.lines,
      CartLine(
        variantId: variant.id,
        name: name,
        unitPrice: variant.promoPrice ?? variant.salePrice,
        taxRate: product.taxRate,
        quantity: '1',
        allowDecimal: product.unit.allowDecimal,
        wholesalePrice: variant.wholesalePrice,
      ),
    ]);
  }

  void setQuantity(String variantId, String quantity) => _set([
    for (final l in state.lines)
      if (l.variantId == variantId) l.copyWith(quantity: quantity) else l,
  ]);

  void toggleWholesale(String variantId) => _set([
    for (final l in state.lines)
      if (l.variantId == variantId) l.copyWith(wholesale: !l.wholesale) else l,
  ]);

  void remove(String variantId) => _set([
    for (final l in state.lines)
      if (l.variantId != variantId) l,
  ]);

  /// Clé stable pour tous les essais d'une même vente.
  String keyForAttempt() {
    final key = state.idempotencyKey ?? newIdempotencyKey();
    if (state.idempotencyKey == null) {
      state = CartState(lines: state.lines, idempotencyKey: key);
    }
    return key;
  }

  void clear() => state = const CartState();

  // Tout changement de contenu invalide la clé : ce n'est plus la même vente.
  void _set(List<CartLine> lines) => state = CartState(lines: lines);

  static String _fmtQty(int milli) {
    final whole = milli ~/ 1000;
    final frac = (milli % 1000).toString().padLeft(3, '0');
    return frac == '000' ? '$whole' : '$whole.$frac';
  }
}

final cartProvider = NotifierProvider<CartNotifier, CartState>(
  CartNotifier.new,
);
