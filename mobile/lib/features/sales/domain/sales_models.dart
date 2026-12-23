import '../../sectors/domain/sector_models.dart';
import '../../sectors/domain/sector_pricing.dart';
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
    this.saleUnitName,
    this.saleUnitQuantity,
    this.saleUnitPrice,
    this.dimensions,
  });

  factory ReceiptLine.fromJson(Map<String, dynamic> j) {
    final variant = j['variantName'] as String?;
    final product = j['productName'] as String;
    final unit = j['saleUnit'] as Map<String, dynamic>?;
    return ReceiptLine(
      id: j['id'] as String?,
      name: variant == null || variant.isEmpty
          ? product
          : '$product — $variant',
      quantity: j['quantity'] as String,
      unitPrice: j['unitPrice'] as String,
      lineTotal: j['lineTotal'] as String,
      saleUnitName: unit?['name'] as String?,
      saleUnitQuantity: unit?['quantity'] as String?,
      saleUnitPrice: unit?['price'] as String?,
      dimensions: j['dimensions'] as String?,
    );
  }

  final String? id;
  final String name;
  final String quantity;
  final String unitPrice;
  final String lineTotal;

  /// Conditionnement vendu (« Carton ») : quantité et prix du conditionnement.
  final String? saleUnitName;
  final String? saleUnitQuantity;
  final String? saleUnitPrice;

  /// Découpe : « 2.400 × 1.200 × 3 ».
  final String? dimensions;

  /// Détail imprimé sous le nom : ce que le client a réellement acheté.
  String detail(String Function(String) money) {
    if (saleUnitName != null) {
      return '${shortQty(saleUnitQuantity!)} $saleUnitName × ${money(saleUnitPrice!)}';
    }
    final line = '$quantity × ${money(unitPrice)}';
    return dimensions == null ? line : '$dimensions = $line';
  }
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
///
/// [quantity] est toujours en unités de base, y compris pour un conditionnement ([unit])
/// ou une découpe ([cut]).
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
    this.unit,
    this.cut,
    this.autoPrice,
    this.priceRule,
  });

  final String variantId;
  final String name;
  final String unitPrice; // prix de détail effectif (promo sinon normal)
  final String taxRate;
  final String quantity;
  final bool allowDecimal;

  /// Tarif de gros choisi à la main par le caissier.
  final bool wholesale;
  final String? wholesalePrice;

  /// Remise en pourcentage (« 10 », « 12.5 »), 2 décimales maximum ; null = aucune.
  final String? discountPercent;
  final SaleUnit? unit;
  final Cut? cut;

  /// Prix unitaire calculé sur tout le panier (palier ou client grossiste) ; null = prix courant.
  final String? autoPrice;

  /// Règle appliquée : `tier` ou `wholesale`.
  final String? priceRule;

  /// Un même article peut figurer à l'unité, au carton et en découpes : autant de lignes.
  String get key {
    final c = cut;
    if (unit != null) return '$variantId|u:${unit!.id}';
    if (c != null) return '$variantId|c:${c.length}x${c.width ?? ''}';
    return variantId;
  }

  bool get _packPriced => unit?.salePrice != null;

  String get effectivePrice {
    if (_packPriced) {
      return unitEquivalentPrice(unit!.salePrice!, unit!.factorMilli);
    }
    if (wholesale && wholesalePrice != null) return wholesalePrice!;
    return autoPrice ?? unitPrice;
  }

  int get quantityMilli => parseScaled(quantity, 3) ?? 0;

  /// Ce que le caissier compte : unités, cartons ou pièces coupées (en millièmes).
  int get countMilli {
    if (unit != null) return quantityMilli * 1000 ~/ unit!.factorMilli;
    if (cut != null) return cut!.pieces * 1000;
    return quantityMilli;
  }

  /// Prix d'un conditionnement (prix propre, sinon contenu × prix unitaire).
  String? get packPrice {
    final u = unit;
    if (u == null) return null;
    if (u.salePrice != null) return u.salePrice;
    final v = (parseScaled(effectivePrice, 4) ?? 0) * u.factorMilli;
    final p = (v + 500) ~/ 1000;
    return '${p ~/ 10000}.${(p % 10000).toString().padLeft(4, '0')}';
  }

  /// « 2 × Carton », « 2.400 × 1.200 × 3 » ou null pour une vente ordinaire.
  String? get detail {
    if (unit != null) return '${shortMilli(countMilli)} × ${unit!.name}';
    if (cut != null) return cutLabel(cut!);
    return null;
  }

  CartLine _with({
    String? quantity,
    bool? wholesale,
    String? Function()? discountPercent,
    Cut? cut,
    ({String? price, String? rule})? auto,
  }) => CartLine(
    variantId: variantId,
    name: name,
    unitPrice: unitPrice,
    taxRate: taxRate,
    quantity: quantity ?? this.quantity,
    allowDecimal: allowDecimal,
    wholesale: wholesale ?? this.wholesale,
    wholesalePrice: wholesalePrice,
    discountPercent: discountPercent == null
        ? this.discountPercent
        : discountPercent(),
    unit: unit,
    cut: cut ?? this.cut,
    autoPrice: auto == null ? autoPrice : auto.price,
    priceRule: auto == null ? priceRule : auto.rule,
  );

  CartLine withDiscount(String? percent) =>
      _with(discountPercent: () => percent);

  CartLine withAutoPrice(String? price, String? rule) =>
      _with(auto: (price: price, rule: rule));

  CartLine withCut(Cut cut, String quantity) =>
      _with(cut: cut, quantity: quantity);

  CartLine copyWith({String? quantity, bool? wholesale}) =>
      _with(quantity: quantity, wholesale: wholesale);

  int get grossCents => _packPriced
      ? lineGrossCents(parseScaled(unit!.salePrice!, 4) ?? 0, countMilli)
      : lineGrossCents(parseScaled(effectivePrice, 4) ?? 0, quantityMilli);

  /// Remise = brut × % arrondi demi vers le haut (même règle que le serveur) ; la taxe porte sur le net.
  int get discountCents => discountPercent == null
      ? 0
      : taxCents(grossCents, parseScaled(discountPercent!, 4) ?? 0);

  int get netCents => grossCents - discountCents;

  int get taxCentsValue => taxCents(netCents, parseScaled(taxRate, 4) ?? 0);

  int get totalCents => netCents + taxCentsValue;
}

/// Applique à tout le panier les paliers et le tarif du client : 6 + 6 d'un même article valent 12.
List<CartLine> repriceLines(
  List<CartLine> lines,
  SectorData sectors, {
  required bool wholesaleCustomer,
}) {
  if (!sectors.has(Sector.wholesale)) {
    return [
      for (final l in lines)
        l.autoPrice == null ? l : l.withAutoPrice(null, null),
    ];
  }
  final totals = <String, int>{};
  for (final l in lines) {
    totals[l.variantId] = (totals[l.variantId] ?? 0) + l.quantityMilli;
  }
  return [
    for (final l in lines)
      if (l.wholesale)
        l.withAutoPrice(null, null)
      else
        () {
          final r = unitPriceFor(
            basePrice: l.unitPrice,
            wholesalePrice: l.wholesalePrice,
            wholesaleCustomer: wholesaleCustomer,
            tiers: sectors.tiers[l.variantId] ?? const [],
            totalMilli: totals[l.variantId]!,
          );
          return l.withAutoPrice(r.rule == null ? null : r.price, r.rule);
        }(),
  ];
}
