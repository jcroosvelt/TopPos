import 'package:material_ui/material_ui.dart';

import 'brand_colors.dart';

/// Espacements et rayons partagés : un seul jeu de valeurs pour toute l'application.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double radius = 12;
}

abstract final class AppTheme {
  static ThemeData light() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: BrandColors.blue,
          brightness: Brightness.light,
        ).copyWith(
          primary: BrandColors.blue,
          onPrimary: BrandColors.onBlue,
          secondary: BrandColors.orange,
          onSecondary: BrandColors.onOrange,
          surface: BrandColors.surface,
          error: BrandColors.error,
        );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: BrandColors.surface,
      appBarTheme: const AppBarTheme(
        backgroundColor: BrandColors.blue,
        foregroundColor: BrandColors.onBlue,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radius),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      // Cibles tactiles minimales pour un usage en caisse.
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
    );
  }
}
