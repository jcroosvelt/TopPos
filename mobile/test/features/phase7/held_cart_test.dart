import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toppos/features/catalog/domain/catalog_models.dart';
import 'package:toppos/features/sales/presentation/sales_providers.dart';

Product product(String id, String name) => Product(
  id: 'p$id',
  name: name,
  unit: const UnitRef(id: 'u', code: 'pce', allowDecimal: false),
  trackStock: true,
  isActive: true,
  variants: [
    Variant(
      id: 'v$id',
      name: null,
      sku: 'S$id',
      barcodes: const [],
      salePrice: '10.00',
      costPrice: null,
      minStock: '0',
    ),
  ],
);

void main() {
  test('mise en attente et reprise : le panier courant est conservé', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final cart = c.read(cartProvider.notifier);
    final a = product('1', 'Savon');
    final b = product('2', 'Eau');
    cart.add(a, a.variants.first);
    cart.holdCurrent();
    expect(c.read(cartProvider).isEmpty, isTrue);
    expect(c.read(heldCartsProvider), hasLength(1));

    cart.add(b, b.variants.first);
    cart.resume(0); // reprend « Savon », met « Eau » de côté
    expect(c.read(cartProvider).lines.single.name, 'Savon');
    expect(c.read(heldCartsProvider).single.lines.single.name, 'Eau');
    expect(c.read(cartProvider).totalCents, 1000);
  });
}
