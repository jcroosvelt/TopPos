import '../../sectors/domain/lot_entry.dart';

class SupplierRef {
  const SupplierRef({required this.id, required this.name});

  factory SupplierRef.fromJson(Map<String, dynamic> j) =>
      SupplierRef(id: j['id'] as String, name: j['name'] as String);

  final String id;
  final String name;
}

class SupplierBalance {
  const SupplierBalance({
    required this.id,
    required this.name,
    required this.balance,
  });

  factory SupplierBalance.fromJson(Map<String, dynamic> j) => SupplierBalance(
    id: j['id'] as String,
    name: j['name'] as String,
    balance: j['balance'] as String,
  );

  final String id;
  final String name;

  /// Positif : nous devons ce montant au fournisseur.
  final String balance;
}

class PurchaseSummary {
  const PurchaseSummary({
    required this.id,
    required this.number,
    required this.supplierName,
    required this.total,
    required this.paid,
    required this.due,
    required this.createdAt,
  });

  factory PurchaseSummary.fromJson(Map<String, dynamic> j) => PurchaseSummary(
    id: j['id'] as String,
    number: j['number'] as String,
    supplierName: (j['supplier'] as Map<String, dynamic>)['name'] as String,
    total: j['total'] as String,
    paid: j['paid'] as String,
    due: j['due'] as String,
    createdAt: DateTime.parse(j['createdAt'] as String),
  );

  final String id;
  final String number;
  final String supplierName;
  final String total;
  final String paid;
  final String due;
  final DateTime createdAt;
}

/// Ligne d'achat en cours de saisie.
class PurchaseLineInput {
  const PurchaseLineInput({
    required this.variantId,
    required this.label,
    required this.quantity,
    required this.unitCost,
    this.lots,
  });

  final String variantId;
  final String label;
  final String quantity;
  final String unitCost;

  /// Lots reçus (articles suivis par lots).
  final List<LotEntry>? lots;
}
