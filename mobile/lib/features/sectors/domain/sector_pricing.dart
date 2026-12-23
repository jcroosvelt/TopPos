import '../../sales/domain/money.dart';
import 'sector_models.dart';

/// Règles de prix des extensions grossiste et quincaillerie — copie exacte de
/// `backend/src/sectors/pricing/pricing.ts`, en arithmétique entière. Le serveur recalcule tout :
/// un écart ici ferait refuser à la synchronisation une vente encaissée hors ligne.

/// Prix d'une unité de base : prix courant, abaissé par le tarif de gros du client puis par
/// le palier atteint. [rule] : `tier`, `wholesale` ou null.
({String price, String? rule}) unitPriceFor({
  required String basePrice,
  required String? wholesalePrice,
  required bool wholesaleCustomer,
  required List<PriceTier> tiers,
  required int totalMilli,
}) {
  var price = basePrice;
  String? rule;
  int p4(String s) => parseScaled(s, 4) ?? 0;
  if (wholesaleCustomer &&
      wholesalePrice != null &&
      p4(wholesalePrice) < p4(price)) {
    price = wholesalePrice;
    rule = 'wholesale';
  }
  for (final t in tiers) {
    if (totalMilli >= (parseScaled(t.minQuantity, 3) ?? 0) &&
        p4(t.unitPrice) < p4(price)) {
      price = t.unitPrice;
      rule = 'tier';
    }
  }
  return (price: price, rule: rule);
}

/// Quantité facturée d'une découpe, en millièmes, arrondie demi vers le haut
/// (longueur × largeur × pièces) ; null si une dimension est invalide ou le total nul.
int? cutMilli(Cut cut) {
  final l = parseScaled(cut.length, 3);
  final w = cut.width == null ? null : parseScaled(cut.width!, 3);
  if (l == null || (cut.width != null && w == null) || cut.pieces < 1) {
    return null;
  }
  final total = w == null ? l * cut.pieces : (l * w * cut.pieces + 500) ~/ 1000;
  return total > 0 ? total : null;
}

/// « 2.400 × 1.200 × 3 » — même libellé que le reçu du serveur.
String cutLabel(Cut cut) => [cut.length, ?cut.width]
    .map((v) => formatMilli(parseScaled(v, 3) ?? 0))
    .followedBy(['${cut.pieces}'])
    .join(' × ');

/// Prix unitaire équivalent d'un conditionnement à prix propre (4 décimales, demi vers le haut).
String unitEquivalentPrice(String packPrice, int factorMilli) {
  final p = parseScaled(packPrice, 4) ?? 0;
  final v = (p * 1000 * 2 + factorMilli) ~/ (2 * factorMilli);
  return '${v ~/ 10000}.${(v % 10000).toString().padLeft(4, '0')}';
}

/// Millièmes → « 1.250 » (toujours 3 décimales, comme l'API).
String formatMilli(int milli) =>
    '${milli ~/ 1000}.${(milli % 1000).toString().padLeft(3, '0')}';

/// Millièmes → « 2 » ou « 1.250 » (affichage : sans décimales inutiles).
String shortMilli(int milli) =>
    milli % 1000 == 0 ? '${milli ~/ 1000}' : formatMilli(milli);

/// « 12.000 » → « 12 » ; « 1.500 » reste « 1.500 ».
String shortQty(String q) {
  final v = parseScaled(q, 3);
  return v == null ? q : shortMilli(v);
}
