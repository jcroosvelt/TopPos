/// Part d'une entrée de stock : numéro de lot, dernier jour d'utilisation, quantité.
class LotEntry {
  const LotEntry({
    required this.lotNumber,
    required this.expiryDate,
    required this.quantity,
  });

  final String lotNumber;
  final String expiryDate;
  final String quantity;

  Map<String, dynamic> toJson() => {
    'lotNumber': lotNumber,
    'expiryDate': expiryDate,
    'quantity': quantity,
  };
}
