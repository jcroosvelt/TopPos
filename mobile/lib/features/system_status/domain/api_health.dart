/// État de l'API tel que rapporté par `GET /health`.
class ApiHealth {
  const ApiHealth({
    required this.service,
    required this.version,
    required this.latency,
  });

  final String service;
  final String version;

  /// Durée aller-retour mesurée côté client.
  final Duration latency;
}

/// Échec de la vérification : l'API est injoignable ou répond de façon invalide.
/// Le message est destiné à l'utilisateur ; il ne contient aucun détail interne.
class HealthCheckException implements Exception {
  const HealthCheckException(this.message);

  final String message;

  @override
  String toString() => 'HealthCheckException: $message';
}
