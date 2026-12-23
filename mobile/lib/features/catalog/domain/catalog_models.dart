/// Quantités et prix : chaînes décimales (jamais de `double`), comme sur l'API.
final RegExp moneyPattern = RegExp(r'^\d{1,14}(\.\d{1,4})?$');
final RegExp quantityPattern = RegExp(r'^\d{1,15}(\.\d{1,3})?$');

class UnitRef {
  const UnitRef({
    required this.id,
    required this.code,
    required this.allowDecimal,
  });

  factory UnitRef.fromJson(Map<String, dynamic> j) => UnitRef(
    id: j['id'] as String,
    code: j['code'] as String,
    allowDecimal: (j['allowDecimal'] as bool?) ?? false,
  );

  final String id;
  final String code;
  final bool allowDecimal;
}

class Branch {
  const Branch({required this.id, required this.name});

  factory Branch.fromJson(Map<String, dynamic> j) =>
      Branch(id: j['id'] as String, name: j['name'] as String);

  final String id;
  final String name;
}

class Category {
  const Category({required this.id, required this.name});

  factory Category.fromJson(Map<String, dynamic> j) =>
      Category(id: j['id'] as String, name: j['name'] as String);

  final String id;
  final String name;
}

class Variant {
  const Variant({
    required this.id,
    required this.name,
    required this.sku,
    required this.barcodes,
    required this.salePrice,
    required this.costPrice,
    required this.minStock,
    this.promoPrice,
    this.wholesalePrice,
    this.isActive = true,
    this.version = 1,
  });

  factory Variant.fromJson(Map<String, dynamic> j) => Variant(
    id: j['id'] as String,
    name: j['name'] as String?,
    sku: j['sku'] as String,
    barcodes: [
      for (final b in (j['barcodes'] as List<dynamic>? ?? const []))
        (b as Map<String, dynamic>)['code'] as String,
    ],
    salePrice: j['salePrice'] as String,
    costPrice: j['costPrice'] as String?,
    minStock: j['minStock'] as String,
    promoPrice: j['promoPrice'] as String?,
    wholesalePrice: j['wholesalePrice'] as String?,
    isActive: (j['isActive'] as bool?) ?? true,
    version: (j['version'] as num?)?.toInt() ?? 1,
  );

  final String? promoPrice;
  final String? wholesalePrice;
  final bool isActive;
  final int version;
  final String id;
  final String? name;
  final String sku;
  final List<String> barcodes;
  final String salePrice;
  final String? costPrice;
  final String minStock;
}

class Product {
  const Product({
    required this.id,
    required this.name,
    required this.unit,
    required this.trackStock,
    required this.isActive,
    required this.variants,
    this.taxRate = '0',
    this.categoryId,
    this.version = 1,
    this.trackLots = false,
    this.measureKind,
  });

  factory Product.fromJson(Map<String, dynamic> j) => Product(
    id: j['id'] as String,
    name: j['name'] as String,
    unit: UnitRef.fromJson(j['unit'] as Map<String, dynamic>),
    trackStock: j['trackStock'] as bool,
    isActive: j['isActive'] as bool,
    taxRate: (j['taxRate'] as String?) ?? '0',
    categoryId: j['categoryId'] as String?,
    trackLots: (j['trackLots'] as bool?) ?? false,
    measureKind: j['measureKind'] as String?,
    version: (j['version'] as num?)?.toInt() ?? 1,
    variants: [
      for (final v in j['variants'] as List<dynamic>)
        Variant.fromJson(v as Map<String, dynamic>),
    ],
  );

  final String id;
  final String name;
  final UnitRef unit;
  final bool trackStock;
  final bool isActive;
  final List<Variant> variants;
  final String taxRate;
  final String? categoryId;
  final int version;

  /// Suivi par lots et péremption (extension pharmacie).
  final bool trackLots;

  /// Vente à la dimension (extension quincaillerie) : `length`, `area` ou null.
  final String? measureKind;
}

class StockBalance {
  const StockBalance({
    required this.variantId,
    required this.productName,
    required this.variantName,
    required this.sku,
    required this.quantity,
    required this.minStock,
    this.trackLots = false,
  });

  factory StockBalance.fromJson(Map<String, dynamic> j) => StockBalance(
    variantId: j['variantId'] as String,
    productName: j['productName'] as String,
    variantName: j['variantName'] as String?,
    sku: j['sku'] as String,
    quantity: j['quantity'] as String,
    minStock: j['minStock'] as String,
    trackLots: (j['trackLots'] as bool?) ?? false,
  );

  final String variantId;
  final String productName;
  final String? variantName;
  final String sku;
  final String quantity;
  final String minStock;
  final bool trackLots;
}

class StockAlert {
  const StockAlert({
    required this.variantId,
    required this.productName,
    required this.sku,
    required this.quantity,
    required this.minStock,
  });

  factory StockAlert.fromJson(Map<String, dynamic> j) => StockAlert(
    variantId: j['variantId'] as String,
    productName: j['productName'] as String,
    sku: j['sku'] as String,
    quantity: j['quantity'] as String,
    minStock: j['minStock'] as String,
  );

  final String variantId;
  final String productName;
  final String sku;
  final String quantity;
  final String minStock;
}

/// Types de mouvement saisissables à la main et leurs règles d'interface
/// (le serveur reste l'autorité).
enum MovementKind {
  initial('initial', 'Stock initial'),
  receipt('receipt', 'Réception'),
  issue('issue', 'Sortie'),
  increase('adjustment', 'Ajustement (+)'),
  decrease('adjustment', 'Ajustement (−)'),
  loss('loss', 'Perte'),
  damage('damage', 'Casse');

  const MovementKind(this.apiType, this.label);

  final String apiType;
  final String label;

  bool get needsReason =>
      this == increase || this == decrease || this == loss || this == damage;

  /// Entrée de stock : les lots reçus sont à préciser pour un article suivi par lots.
  bool get isEntry => this == initial || this == receipt || this == increase;

  String? get direction => switch (this) {
    increase => 'increase',
    decrease => 'decrease',
    _ => null,
  };
}
