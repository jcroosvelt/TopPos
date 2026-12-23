import '../../catalog/domain/catalog_models.dart';
import 'sector_models.dart';
import 'sector_pricing.dart';

/// Résultat de la lecture d'un code.
sealed class ScanResult {
  const ScanResult();
}

class ScanHit extends ScanResult {
  const ScanHit(this.product, this.variant, {this.quantity, this.unit});

  final Product product;
  final Variant variant;

  /// Poids lu sur l'étiquette de balance ; null = une unité.
  final String? quantity;
  final SaleUnit? unit;
}

/// Étiquette de balance reconnue mais inutilisable (clé fausse, code inconnu…).
class ScanProblem extends ScanResult {
  const ScanProblem(this.message);

  final String message;
}

int ean13CheckDigit(String first12) {
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    sum += int.parse(first12[i]) * (i.isEven ? 1 : 3);
  }
  return (10 - (sum % 10)) % 10;
}

/// Résout un code : code-barres ou SKU enregistré, conditionnement, puis étiquette de
/// balance `PP AAAAA QQQQQ C`. Null = code inconnu.
ScanResult? resolveScan(
  String code,
  Iterable<Product> products,
  SectorData sectors,
) {
  ({Product p, Variant v})? byId(String variantId) {
    for (final p in products) {
      for (final v in p.variants) {
        if (v.id == variantId) return (p: p, v: v);
      }
    }
    return null;
  }

  final q = code.trim();
  if (q.isEmpty) return null;
  for (final p in products) {
    for (final v in p.variants) {
      if (v.barcodes.contains(q) || v.sku.toLowerCase() == q.toLowerCase()) {
        return ScanHit(p, v);
      }
    }
  }
  for (final units in sectors.units.values) {
    for (final u in units) {
      if (u.barcode != q) continue;
      final hit = byId(u.variantId);
      return hit == null ? null : ScanHit(hit.p, hit.v, unit: u);
    }
  }
  if (!RegExp(r'^\d{13}$').hasMatch(q)) return null;
  for (final f in sectors.scaleFormats) {
    if (!q.startsWith(f.prefix)) continue;
    if (ean13CheckDigit(q.substring(0, 12)) != int.parse(q[12])) {
      return const ScanProblem(
        'Clé de contrôle incorrecte : rescannez l’étiquette.',
      );
    }
    var milli = int.parse(q.substring(7, 12));
    for (var i = f.decimals; i < 3; i++) {
      milli *= 10;
    }
    if (milli == 0) return const ScanProblem('Étiquette de poids nul.');
    final plu = q.substring(2, 7);
    final id = sectors.plus[plu];
    final hit = id == null ? null : byId(id);
    if (hit == null) {
      return ScanProblem('Aucun article pour le code balance $plu.');
    }
    return ScanHit(hit.p, hit.v, quantity: formatMilli(milli));
  }
  return null;
}
