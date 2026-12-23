import '../../catalog/domain/catalog_models.dart';
import '../../sales/domain/money.dart';
import '../../sales/domain/sales_models.dart';
import 'sector_models.dart';

/// Reste à payer d'une ligne de commande, en millièmes.
int dueMilli(Map<String, dynamic> item) => item['status'] == 'cancelled'
    ? 0
    : (parseScaled(item['quantity'] as String, 3) ?? 0) -
          (parseScaled(item['paidQuantity'] as String, 3) ?? 0);

/// Montant d'une addition partagée, calculé comme une vente ordinaire. Null si un article
/// manque au catalogue local : l'appareil ne devine pas un prix.
int? partialBillCents(
  List<({String variantId, String quantity})> lines,
  Iterable<Product> catalog,
  SectorData sectors,
) {
  final variants = {
    for (final p in catalog)
      for (final v in p.variants) v.id: (p, v),
  };
  final cart = <CartLine>[];
  for (final l in lines) {
    final found = variants[l.variantId];
    if (found == null) return null;
    final (p, v) = found;
    cart.add(
      CartLine(
        variantId: v.id,
        name: p.name,
        unitPrice: v.promoPrice ?? v.salePrice,
        taxRate: p.taxRate,
        quantity: l.quantity,
        allowDecimal: p.unit.allowDecimal,
        wholesalePrice: v.wholesalePrice,
      ),
    );
  }
  return repriceLines(
    cart,
    sectors,
    wholesaleCustomer: false,
  ).fold<int>(0, (a, l) => a + l.totalCents);
}
