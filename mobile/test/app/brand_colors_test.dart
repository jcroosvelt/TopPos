import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toppos/app/theme/brand_colors.dart';

double _luminance(Color c) {
  double channel(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

double contrast(Color a, Color b) {
  final l1 = _luminance(a);
  final l2 = _luminance(b);
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

void main() {
  // WCAG 2.1 AA : 4.5:1 pour le texte courant.
  test('le texte blanc sur le bleu de marque respecte AA', () {
    expect(
      contrast(BrandColors.onBlue, BrandColors.blue),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('le texte bleu nuit sur l\'orange de marque respecte AA', () {
    expect(
      contrast(BrandColors.onOrange, BrandColors.orange),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('le bleu sur le fond clair respecte AA', () {
    expect(
      contrast(BrandColors.blue, BrandColors.surface),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('succès et erreur sont lisibles sur le fond clair', () {
    expect(
      contrast(BrandColors.success, BrandColors.surface),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      contrast(BrandColors.error, BrandColors.surface),
      greaterThanOrEqualTo(4.5),
    );
  });

  test('documente pourquoi le texte blanc sur orange est interdit', () {
    expect(
      contrast(const Color(0xFFFFFFFF), BrandColors.orange),
      lessThan(4.5),
    );
  });
}
