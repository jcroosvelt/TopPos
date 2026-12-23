class Customer {
  const Customer({
    required this.id,
    required this.name,
    required this.creditLimit,
    required this.balance,
    required this.availableCredit,
    required this.isActive,
    required this.version,
    this.phone,
    this.email,
    this.address,
    this.notes,
    this.priceGroup = 'retail',
  });

  factory Customer.fromJson(Map<String, dynamic> j) => Customer(
    id: j['id'] as String,
    name: j['name'] as String,
    phone: j['phone'] as String?,
    email: j['email'] as String?,
    address: j['address'] as String?,
    notes: j['notes'] as String?,
    priceGroup: (j['priceGroup'] as String?) ?? 'retail',
    creditLimit: j['creditLimit'] as String,
    balance: j['balance'] as String,
    availableCredit: j['availableCredit'] as String,
    isActive: (j['isActive'] as bool?) ?? true,
    version: (j['version'] as num?)?.toInt() ?? 1,
  );

  final String id;
  final String name;
  final String? phone;
  final String? email;
  final String? address;
  final String? notes;

  /// `retail` ou `wholesale` (extension grossiste).
  final String priceGroup;
  final String creditLimit;

  /// Solde dû par le client (négatif = avance en sa faveur).
  final String balance;
  final String availableCredit;
  final bool isActive;
  final int version;
}

class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.type,
    required this.amount,
    required this.createdAt,
    this.note,
  });

  factory LedgerEntry.fromJson(Map<String, dynamic> j) => LedgerEntry(
    id: j['id'] as String,
    type: j['type'] as String,
    amount: j['amount'] as String,
    note: j['note'] as String?,
    createdAt: DateTime.parse(j['createdAt'] as String),
  );

  final String id;
  final String type;
  final String amount;
  final String? note;
  final DateTime createdAt;

  String get label => switch (type) {
    'sale_credit' => 'Vente à crédit',
    'payment' => 'Règlement',
    'void_credit' => 'Annulation de vente',
    'adjustment' => 'Ajustement',
    _ => type,
  };
}

class CustomerLedger {
  const CustomerLedger({required this.items, required this.balance});

  factory CustomerLedger.fromJson(Map<String, dynamic> j) => CustomerLedger(
    items: [
      for (final e in j['items'] as List<dynamic>)
        LedgerEntry.fromJson(e as Map<String, dynamic>),
    ],
    balance: j['balance'] as String,
  );

  final List<LedgerEntry> items;
  final String balance;
}
