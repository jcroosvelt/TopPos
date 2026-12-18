import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:toppos/features/sales/domain/receipt_pdf.dart';
import 'package:toppos/features/sales/domain/money.dart';
import 'package:toppos/features/sales/domain/sales_models.dart';

Map<String, dynamic> receiptJson({String status = 'completed'}) => {
  'id': 's1',
  'number': 'V-001',
  'status': status,
  'createdAt': '2026-12-18T10:00:00.000Z',
  'business': {'name': 'Boutique Éclair'},
  'branch': {'name': 'Principale'},
  'cashier': {'name': 'Jean'},
  'currency': 'HTG',
  'subtotal': '60.0000',
  'discountTotal': '0.0000',
  'taxTotal': '0.0000',
  'total': '60.0000',
  'tendered': '20.0000',
  'changeGiven': '0.0000',
  'creditAmount': '40.0000',
  'customer': {'name': 'Marie'},
  'returns': [],
  'lines': [
    {
      'productName': 'Savon',
      'variantName': '',
      'quantity': '2',
      'unitPrice': '30.0000',
      'lineTotal': '60.0000',
    },
  ],
  'payments': [
    {'methodName': 'Espèces', 'amount': '20.0000'},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('reçu PDF : document valide généré localement, sans réseau', () async {
    final bytes = await buildReceiptPdf(Receipt.fromJson(receiptJson()));
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    expect(bytes.length, greaterThan(800));
  });

  test('reçu PDF : vente annulée et à crédit sont aussi imprimables', () async {
    final j = receiptJson(status: 'voided')..['voidReason'] = 'erreur';
    final bytes = await buildReceiptPdf(Receipt.fromJson(j));
    expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
  });

  test('remise en pourcentage : même arithmétique que le serveur (taxe sur le net)', () {
    const line = CartLine(
      variantId: 'v',
      name: 'Savon',
      unitPrice: '10.0000',
      taxRate: '10.0000',
      quantity: '3',
      allowDecimal: false,
      discountPercent: '10',
    );
    // brut 30,00 ; remise 3,00 ; net 27,00 ; taxe 2,70 ; total 29,70
    expect(line.grossCents, 3000);
    expect(line.discountCents, 300);
    expect(line.netCents, 2700);
    expect(line.taxCentsValue, 270);
    expect(line.totalCents, 2970);
    expect(formatCents(line.totalCents), '29.70');
    // Arrondi demi vers le haut : 33,33 × 12,5 % = 4,166… → 4,17
    const odd = CartLine(
      variantId: 'v',
      name: 'x',
      unitPrice: '33.33',
      taxRate: '0',
      quantity: '1',
      allowDecimal: false,
      discountPercent: '12.5',
    );
    expect(odd.discountCents, 417);
    expect(odd.withDiscount(null).discountCents, 0);
  });
}
