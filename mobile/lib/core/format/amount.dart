/// Montant serveur (`"1234.5000"`) → texte à 2 décimales avec séparateur de milliers (espace fine).
/// Purement visuel : les montants restent des chaînes, jamais des flottants.
String showAmount(String raw) {
  final neg = raw.startsWith('-');
  final body = neg ? raw.substring(1) : raw;
  final parts = body.split('.');
  var whole = parts.first;
  var frac = parts.length > 1 ? parts[1] : '';
  frac = frac.padRight(2, '0').substring(0, 2);
  final buf = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) buf.write('\u202F');
    buf.write(whole[i]);
  }
  whole = buf.toString();
  return '${neg ? '-' : ''}$whole.$frac';
}

/// Prix unitaire : 2 décimales au minimum, davantage seulement si elles comptent (« 8.3333 »).
String showPrice(String raw) {
  final frac = raw.contains('.') ? raw.split('.')[1] : '';
  final extra = frac.length > 2
      ? frac.substring(2).replaceAll(RegExp(r'0+$'), '')
      : '';
  return '${showAmount(raw)}$extra';
}

/// Vrai si la chaîne décimale est strictement positive.
bool isPositiveAmount(String raw) {
  final t = raw.trim();
  if (t.isEmpty || t.startsWith('-')) return false;
  return RegExp(r'[1-9]').hasMatch(t);
}

/// Saisie → chaîne acceptée par l'API (virgule tolérée), ou null si invalide.
String? parseInput(String input, {int maxDecimals = 2}) {
  final t = input.trim().replaceAll(',', '.');
  if (!RegExp('^\\d{1,14}(\\.\\d{1,$maxDecimals})?\$').hasMatch(t)) return null;
  return t;
}
