/// Configuration de build, injectée par `--dart-define` (jamais de secret ici :
/// tout ce qui est compilé dans l'application est lisible par l'utilisateur).
class AppConfig {
  const AppConfig({required this.apiBaseUrl});

  /// URL de base de l'API, sans slash final (ex. `https://api.example.com/api/v1`).
  final String apiBaseUrl;

  /// Valeur par défaut adaptée au développement local Web/desktop.
  /// Pour l'émulateur Android, utiliser `http://10.0.2.2:3000/api/v1`.
  static const String _defaultDevUrl = 'http://localhost:3000/api/v1';

  static const String _fromEnvironment = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: _defaultDevUrl,
  );

  /// Charge la configuration de build et la valide.
  factory AppConfig.fromEnvironment({required bool isReleaseMode}) {
    return AppConfig.validated(_fromEnvironment, isReleaseMode: isReleaseMode);
  }

  /// Valide et normalise une URL d'API.
  ///
  /// En mode release, HTTPS est obligatoire (exigence de sécurité : aucun trafic
  /// applicatif en clair en production).
  factory AppConfig.validated(String rawUrl, {required bool isReleaseMode}) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw ConfigurationError('API_BASE_URL invalide.');
    }
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      throw ConfigurationError('API_BASE_URL doit utiliser http ou https.');
    }
    if (isReleaseMode && uri.scheme != 'https') {
      throw ConfigurationError(
        'API_BASE_URL doit utiliser HTTPS en production.',
      );
    }
    final normalized = rawUrl.trim().replaceAll(RegExp(r'/+$'), '');
    return AppConfig(apiBaseUrl: normalized);
  }
}

class ConfigurationError implements Exception {
  ConfigurationError(this.message);

  final String message;

  @override
  String toString() => 'ConfigurationError: $message';
}
