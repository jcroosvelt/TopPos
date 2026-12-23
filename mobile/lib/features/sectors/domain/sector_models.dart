import '../../sales/domain/money.dart';

/// Codes des extensions sectorielles (identiques au serveur).
abstract final class Sector {
  static const boutique = 'boutique';
  static const supermarket = 'supermarket';
  static const restaurant = 'restaurant';
  static const pharmacy = 'pharmacy';
  static const hardware = 'hardware';
  static const wholesale = 'wholesale';

  static const labels = {
    boutique: 'Boutique',
    supermarket: 'Supermarché',
    restaurant: 'Restaurant',
    pharmacy: 'Pharmacie',
    hardware: 'Quincaillerie',
    wholesale: 'Grossiste',
  };
}

/// Conditionnement de vente : « Carton » = [factor] unités de base.
class SaleUnit {
  const SaleUnit({
    required this.id,
    required this.variantId,
    required this.name,
    required this.factor,
    this.salePrice,
    this.barcode,
    this.isActive = true,
    this.version = 1,
  });

  factory SaleUnit.fromJson(Map<String, dynamic> j) => SaleUnit(
    id: j['id'] as String,
    variantId: j['variantId'] as String,
    name: j['name'] as String,
    factor: j['factor'] as String,
    salePrice: j['salePrice'] as String?,
    barcode: j['barcode'] as String?,
    isActive: (j['isActive'] as bool?) ?? true,
    version: (j['version'] as num?)?.toInt() ?? 1,
  );

  final String id;
  final String variantId;
  final String name;
  final String factor;

  /// Prix propre au conditionnement ; null = contenu × prix unitaire.
  final String? salePrice;
  final String? barcode;
  final bool isActive;
  final int version;

  int get factorMilli => parseScaled(factor, 3) ?? 0;
}

/// À partir de [minQuantity] unités de base, le prix unitaire devient [unitPrice].
class PriceTier {
  const PriceTier({required this.minQuantity, required this.unitPrice});

  factory PriceTier.fromJson(Map<String, dynamic> j) => PriceTier(
    minQuantity: j['minQuantity'] as String,
    unitPrice: j['unitPrice'] as String,
  );

  final String minQuantity;
  final String unitPrice;
}

/// Format d'étiquette de balance : préfixe EAN (20 à 29) et décimales du poids.
class ScaleFormat {
  const ScaleFormat({required this.prefix, required this.decimals});

  factory ScaleFormat.fromJson(Map<String, dynamic> j) => ScaleFormat(
    prefix: j['prefix'] as String,
    decimals: (j['decimals'] as num).toInt(),
  );

  final String prefix;
  final int decimals;
}

class AisleRef {
  const AisleRef({
    required this.id,
    required this.code,
    required this.name,
    required this.productIds,
  });

  final String id;
  final String code;
  final String name;
  final Set<String> productIds;
}

/// Découpe : longueur × (largeur) × nombre de pièces, en unités de l'article (m, m²).
class Cut {
  const Cut({required this.length, required this.pieces, this.width});

  final String length;
  final String? width;
  final int pieces;

  Cut withPieces(int n) => Cut(length: length, width: width, pieces: n);

  Map<String, Object?> toJson() => {
    'length': length,
    'width': ?width,
    'pieces': pieces,
  };
}

/// Données des extensions actives, reçues à la synchronisation : la caisse applique
/// les mêmes règles que le serveur, y compris hors ligne.
class SectorData {
  const SectorData({
    this.modules = const {},
    this.units = const {},
    this.tiers = const {},
    this.scaleFormats = const [],
    this.plus = const {},
    this.aisles = const [],
  });

  /// `null` = aucune extension : caisse standard.
  factory SectorData.fromJson(Map<String, dynamic>? j) {
    if (j == null) return none;
    List<Map<String, dynamic>> list(String k) => [
      for (final e in (j[k] as List<dynamic>? ?? const []))
        Map<String, dynamic>.from(e as Map),
    ];
    final units = <String, List<SaleUnit>>{};
    for (final u in list('saleUnits').map(SaleUnit.fromJson)) {
      units.putIfAbsent(u.variantId, () => []).add(u);
    }
    final tiers = <String, List<PriceTier>>{};
    for (final t in list('priceTiers')) {
      tiers
          .putIfAbsent(t['variantId'] as String, () => [])
          .add(PriceTier.fromJson(t));
    }
    return SectorData(
      modules: {for (final m in (j['modules'] as List<dynamic>)) m as String},
      units: units,
      tiers: tiers,
      scaleFormats: list('scaleFormats').map(ScaleFormat.fromJson).toList(),
      plus: {
        for (final p in list('plus'))
          p['code'] as String: p['variantId'] as String,
      },
      aisles: [
        for (final a in list('aisles'))
          AisleRef(
            id: a['id'] as String,
            code: a['code'] as String,
            name: a['name'] as String,
            productIds: {
              for (final p in a['productIds'] as List<dynamic>) p as String,
            },
          ),
      ],
    );
  }

  static const none = SectorData();

  final Set<String> modules;

  /// Par variante.
  final Map<String, List<SaleUnit>> units;
  final Map<String, List<PriceTier>> tiers;
  final List<ScaleFormat> scaleFormats;

  /// Code balance (5 chiffres) → variante.
  final Map<String, String> plus;
  final List<AisleRef> aisles;

  bool has(String module) => modules.contains(module);
}
