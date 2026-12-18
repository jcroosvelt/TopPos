import 'money.dart';

class PaymentMethod {
  const PaymentMethod({
    required this.id,
    required this.code,
    required this.name,
    required this.kind,
    required this.isActive,
  });

  factory PaymentMethod.fromJson(Map<String, dynamic> j) => PaymentMethod(
    id: j['id'] as String,
    code: j['code'] as String,
    name: j['name'] as String,
    kind: j['kind'] as String,
    isActive: (j['isActive'] as bool?) ?? true,
  );

  final String id;
  final String code;
  final String name;
  final String kind;
  final bool isActive;

  bool get isCash => kind == 'cash';
}

class CashSession {
  const CashSession({
    required this.id,
    required this.branchId,
    required this.status,
    required this.openingFloat,
    this.countedCash,
    this.expectedCash,
    this.difference,
  });

  factory CashSession.fromJson(Map<String, dynamic> j) => CashSession(
    id: j['id'] as String,
    branchId: j['branchId'] as String,
    status: j['status'] as String,
    openingFloat: j['openingFloat'] as String,
    countedCash: j['countedCash'] as String?,
    expectedCash: j['expectedCash'] as String?,
    difference: j['difference'] as String?,
  );

  final String id;
  final String branchId;
  final String status;
  final String openingFloat;
  final String? countedCash;
  final String? expectedCash;
  final String? difference;

  bool get isOpen => status == 'open';
}

class CashReport {
  const CashReport({
    required this.session,
    required this.salesCount,
    required this.voidedCount,
    required this.salesTotal,
    required this.expected,
    required this.openingFloat,
    required this.deposits,
    required this.withdrawals,
    required this.expenses,
    required this.refundsOut,
    required this.salesIn,
  });

  factory CashReport.fromJson(Map<String, dynamic> j) {
    final c = j['cash'] as Map<String, dynamic>;
    return CashReport(
      session: CashSession.fromJson(j['session'] as Map<String, dynamic>),
      salesCount: j['salesCount'] as int,
      voidedCount: j['voidedCount'] as int,
      salesTotal: j['salesTotal'] as String,
      expected: c['expected'] as String,
      openingFloat: c['openingFloat'] as String,
      deposits: c['deposits'] as String,
      withdrawals: c['withdrawals'] as String,
      expenses: c['expenses'] as String,
      refundsOut: c['refundsOut'] as String,
      salesIn: c['salesIn'] as String,
    );
  }

  final CashSession session;
  final int salesCount;
  final int voidedCount;
  final String salesTotal;
  final String expected;
  final String openingFloat;
  final String deposits;
  final String withdrawals;
  final String expenses;
  final String refundsOut;
  final String salesIn;
}

class SaleSummary {
  const SaleSummary({
    required this.id,
    required this.number,
    required this.status,
    required this.total,
    required this.createdAt,
  });

  factory SaleSummary.fromJson(Map<String, dynamic> j) => SaleSummary(
    id: j['id'] as String,
    number: j['number'] as String,
    status: j['status'] as String,
    total: j['total'] as String,
    createdAt: DateTime.parse(j['createdAt'] as String),
  );

  final String id;
  final String number;
  final String status;
  final String total;
  final DateTime createdAt;

  bool get isVoided => status == 'voided';

  /// Vente locale pas encore confirmée (`pending`, `needs_review`, `failed`).
  bool get isPending =>
      status == 'pending' || status == 'needs_review' || status == 'failed';
}

class ReceiptLine {
  const ReceiptLine({
    this.id,
    required this.name,
    required this.quantity,
    required this.unitPrice,
    required this.lineTotal,
  });

  factory ReceiptLine.fromJson(Map<String, dynamic> j) {
    final variant = j['variantName'] as String?;
    final product = j['productName'] as String;
    return ReceiptLine(
      id: j['id'] as String?,
      name: variant == null || variant.isEmpty
          ? product
          : '$product — $variant',
      quantity: j['quantity'] as String,
      unitPrice: j['unitPrice'] as String,
      lineTotal: j['lineTotal'] as String,
    );
  }

  final String? id;
  final String name;
  final String quantity;
  final String unitPrice;
  final String lineTotal;
}

class ReceiptPayment {
  const ReceiptPayment({required this.name, required this.amount});

  factory ReceiptPayment.fromJson(Map<String, dynamic> j) => ReceiptPayment(
    name: j['methodName'] as String,
    amount: j['amount'] as String,
  );

  final String name;
  final String amount;
}

class Receipt {
  const Receipt({
    required this.id,
    required this.number,
    required this.status,
    required this.createdAt,
    required this.businessName,
    required this.branchName,
    required this.cashierName,
    required this.currency,
    required this.subtotal,
    required this.discountTotal,
    required this.taxTotal,
    required this.total,
    required this.tendered,
    required this.changeGiven,
    this.creditAmount = '0.00',
    this.customerName,
    required this.lines,
    required this.payments,
    required this.hasReturns,
    this.voidReason,
    this.syncState,
    this.syncMessage,
  });

  factory Receipt.fromJson(Map<String, dynamic> j) => Receipt(
    id: j['id'] as String,
    number: j['number'] as String,
    status: j['status'] as String,
    createdAt: DateTime.parse(j['createdAt'] as String),
    businessName: (j['business'] as Map<String, dynamic>)['name'] as String,
    branchName: (j['branch'] as Map<String, dynamic>)['name'] as String,
    cashierName:
        (j['cashier'] as Map<String, dynamic>?)?['name'] as String? ?? '—',
    currency: j['currency'] as String,
    subtotal: j['subtotal'] as String,
    discountTotal: j['discountTotal'] as String,
    taxTotal: j['taxTotal'] as String,
    total: j['total'] as String,
    tendered: j['tendered'] as String,
    changeGiven: j['changeGiven'] as String,
    creditAmount: (j['creditAmount'] as String?) ?? '0.00',
    customerName: (j['customer'] as Map<String, dynamic>?)?['name'] as String?,
    voidReason: j['voidReason'] as String?,
    syncState: j['syncState'] as String?,
    syncMessage: j['syncMessage'] as String?,
    hasReturns: (j['returns'] as List<dynamic>).isNotEmpty,
    lines: [
      for (final l in j['lines'] as List<dynamic>)
        ReceiptLine.fromJson(l as Map<String, dynamic>),
    ],
    payments: [
      for (final p in j['payments'] as List<dynamic>)
        ReceiptPayment.fromJson(p as Map<String, dynamic>),
    ],
  );

  final String id;
  final String number;
  final String status;
  final DateTime createdAt;
  final String businessName;
  final String branchName;
  final String cashierName;
  final String currency;
  final String subtotal;
  final String discountTotal;
  final String taxTotal;
  final String total;
  final String tendered;
  final String changeGiven;

  /// Part non encaissée de la vente (créance sur le client) ; « 0.00 » si payée.
  final String creditAmount;
  final String? customerName;
  final String? voidReason;
  final bool hasReturns;

  /// Vente faite hors ligne pas encore confirmée : `pending`, `needs_review`, `failed`.
  final String? syncState;
  final String? syncMessage;
  final List<ReceiptLine> lines;
  final List<ReceiptPayment> payments;

  bool get isVoided => status == 'voided';
  bool get hasCredit => RegExp(r'[1-9]').hasMatch(creditAmount);
  bool get isLocal => syncState != null;
}

/// Ligne du panier (côté client). Le serveur recalcule tout à l'enregistrement.
class CartLine {
  const CartLine({
    required this.variantId,
    required this.name,
    required this.unitPrice,
    required this.taxRate,
    required this.quantity,
    required this.allowDecimal,
    this.wholesale = false,
    this.wholesalePrice,
    this.discountPercent,
  });

  final String variantId;
  final String name;
  final String unitPrice; // prix de détail effectif (promo sinon normal)
  final String taxRate;
  final String quantity;
  final bool allowDecimal;
  final bool wholesale;
  final String? wholesalePrice;

  /// Remise en pourcentage (« 10 », « 12.5 »), 2 décimales maximum ; null = aucune.
  final String? discountPercent;

  String get effectivePrice =>
      wholesale && wholesalePrice != null ? wholesalePrice! : unitPrice;

  CartLine withDiscount(String? percent) => CartLine(
    variantId: variantId,
    name: name,
    unitPrice: unitPrice,
    taxRate: taxRate,
    quantity: quantity,
    allowDecimal: allowDecimal,
    wholesale: wholesale,
    wholesalePrice: wholesalePrice,
    discountPercent: percent,
  );

  CartLine copyWith({String? quantity, bool? wholesale}) => CartLine(
    variantId: variantId,
    name: name,
    unitPrice: unitPrice,
    taxRate: taxRate,
    quantity: quantity ?? this.quantity,
    allowDecimal: allowDecimal,
    wholesale: wholesale ?? this.wholesale,
    wholesalePrice: wholesalePrice,
    discountPercent: discountPercent,
  );

  int get grossCents => lineGrossCents(
    parseScaled(effectivePrice, 4) ?? 0,
    parseScaled(quantity, 3) ?? 0,
  );

  /// Remise = brut × % arrondi demi vers le haut (même règle que le serveur) ; la taxe porte sur le net.
  int get discountCents => discountPercent == null
      ? 0
      : taxCents(grossCents, parseScaled(discountPercent!, 4) ?? 0);

  int get netCents => grossCents - discountCents;

  int get taxCentsValue => taxCents(netCents, parseScaled(taxRate, 4) ?? 0);

  int get totalCents => netCents + taxCentsValue;
}
