import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../domain/api_health.dart';

abstract interface class HealthRepository {
  Future<ApiHealth> check();
}

class HttpHealthRepository implements HealthRepository {
  HttpHealthRepository({
    required this._client,
    required this._baseUrl,
    this.timeout = const Duration(seconds: 5),
  });

  final http.Client _client;
  final String _baseUrl;
  final Duration timeout;

  @override
  Future<ApiHealth> check() async {
    final stopwatch = Stopwatch()..start();
    final http.Response response;
    try {
      response = await _client
          .get(Uri.parse('$_baseUrl/health'))
          .timeout(timeout);
    } on TimeoutException {
      throw const HealthCheckException("L'API ne répond pas (délai dépassé).");
    } on http.ClientException {
      throw const HealthCheckException("L'API est injoignable.");
    }
    stopwatch.stop();

    if (response.statusCode != 200) {
      throw HealthCheckException(
        "L'API a répondu avec une erreur (${response.statusCode}).",
      );
    }
    try {
      final body =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (body['status'] != 'ok') {
        throw const FormatException('statut inattendu');
      }
      return ApiHealth(
        service: body['service'] as String,
        version: body['version'] as String,
        latency: stopwatch.elapsed,
      );
    } on FormatException {
      throw const HealthCheckException("Réponse de l'API invalide.");
    } on TypeError {
      throw const HealthCheckException("Réponse de l'API invalide.");
    }
  }
}
