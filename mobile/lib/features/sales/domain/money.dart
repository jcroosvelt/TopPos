/// Arithmétique monétaire en entiers (jamais de flottants) — sert uniquement à
/// l'**estimation** affichée en caisse ; le serveur reste l'autorité sur les totaux.
///
/// Les montants sont des centièmes (`int`), les prix des dix-millièmes,
/// les quantités des millièmes, les taux des dix-millièmes de %.
library;

/// Convertit une chaîne décimale en entier mis à l'échelle `10^scale`
/// (troncature au-delà ; `null` si la chaîne est invalide).
int? parseScaled(String input, int scale) {
  final m = RegExp(r'^(\d+)(?:[.,](\d*))?$').firstMatch(input.trim());
  if (m == null) return null;
  final whole = int.parse(m.group(1)!);
  var frac = (m.group(2) ?? '').padRight(scale, '0');
  frac = frac.substring(0, scale);
  var factor = 1;
  for (var i = 0; i < scale; i++) {
    factor *= 10;
  }
  return whole * factor + (scale == 0 ? 0 : int.parse(frac));
}

/// Centièmes → texte « 12.50 ».
String formatCents(int cents) {
  final neg = cents < 0;
  final abs = cents.abs();
  final s = '${abs ~/ 100}.${(abs % 100).toString().padLeft(2, '0')}';
  return neg ? '-$s' : s;
}

/// prix (×10⁴) × quantité (×10³) → centièmes, arrondi demi vers le haut.
int lineGrossCents(int price4, int qty3) => (price4 * qty3 + 50000) ~/ 100000;

/// montant (centièmes) × taux (×10⁴ %) → centièmes, arrondi demi vers le haut.
int taxCents(int netCents, int rate4) => (netCents * rate4 + 500000) ~/ 1000000;
