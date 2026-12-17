import 'package:material_ui/material_ui.dart';

/// Couleurs de marque TopPos, mesurées sur le logo fourni (voir docs/BRAND.md).
///
/// Règle d'accessibilité : l'orange n'atteint le contraste AA (4,5:1) ni avec du
/// texte blanc (~3,0:1) ni avec le bleu de marque (~3,9:1). Il est réservé aux
/// accents et associé à un bleu nuit plus sombre (`onOrange`). Ces contrastes
/// sont vérifiés par `test/app/brand_colors_test.dart`.
abstract final class BrandColors {
  /// Bleu du lettrage « POS ».
  static const Color blue = Color(0xFF00347C);

  /// Orange du lettrage « Top ».
  static const Color orange = Color(0xFFFC6414);

  static const Color onBlue = Color(0xFFFFFFFF);
  static const Color onOrange = Color(0xFF001F4D);

  static const Color surface = Color(0xFFF7F8FA);
  static const Color error = Color(0xFFB3261E);
  static const Color success = Color(0xFF1B7F3B);
}
