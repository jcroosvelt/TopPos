import 'package:flutter_test/flutter_test.dart';
import 'package:toppos/core/config/app_config.dart';

void main() {
  group('AppConfig.validated', () {
    test('accepte HTTPS en production et retire le slash final', () {
      final config = AppConfig.validated(
        'https://api.example.com/api/v1/',
        isReleaseMode: true,
      );
      expect(config.apiBaseUrl, 'https://api.example.com/api/v1');
    });

    test('accepte HTTP hors production (développement local)', () {
      final config = AppConfig.validated(
        'http://localhost:3000/api/v1',
        isReleaseMode: false,
      );
      expect(config.apiBaseUrl, 'http://localhost:3000/api/v1');
    });

    test('refuse HTTP en production', () {
      expect(
        () => AppConfig.validated(
          'http://api.example.com/api/v1',
          isReleaseMode: true,
        ),
        throwsA(isA<ConfigurationError>()),
      );
    });

    for (final bad in [
      '',
      'pas une url',
      'ftp://example.com',
      '/relatif',
      'https://',
    ]) {
      test('refuse une URL invalide : "$bad"', () {
        expect(
          () => AppConfig.validated(bad, isReleaseMode: false),
          throwsA(isA<ConfigurationError>()),
        );
      });
    }
  });
}
