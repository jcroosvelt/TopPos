import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:toppos/features/system_status/data/health_repository.dart';
import 'package:toppos/features/system_status/domain/api_health.dart';

HttpHealthRepository repo(MockClientHandler handler, {Duration? timeout}) =>
    HttpHealthRepository(
      client: MockClient(handler),
      baseUrl: 'https://api.example.com/api/v1',
      timeout: timeout ?? const Duration(seconds: 5),
    );

http.Response json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test(
    'interroge GET {baseUrl}/health et retourne les informations du service',
    () async {
      late Uri requested;
      final result = await repo((request) async {
        requested = request.url;
        return json({
          'status': 'ok',
          'service': 'toppos-api',
          'version': '0.1.0',
        });
      }).check();

      expect(requested.toString(), 'https://api.example.com/api/v1/health');
      expect(result.service, 'toppos-api');
      expect(result.version, '0.1.0');
    },
  );

  test('traduit un statut HTTP non 200 en erreur compréhensible', () {
    expect(
      repo((_) async => json({'error': 'x'}, 503)).check(),
      throwsA(
        isA<HealthCheckException>().having(
          (e) => e.message,
          'message',
          contains('503'),
        ),
      ),
    );
  });

  test('traduit une panne réseau en « injoignable » sans exposer le détail technique', () {
    expect(
      repo(
        (_) async =>
            throw http.ClientException('SocketException: 10.0.0.5 refused'),
      ).check(),
      throwsA(
        isA<HealthCheckException>().having(
          (e) => e.message,
          'message',
          allOf(contains('injoignable'), isNot(contains('10.0.0.5'))),
        ),
      ),
    );
  });

  test('traduit un dépassement de délai', () {
    expect(
      repo(
        (_) => Completer<http.Response>().future,
        timeout: const Duration(milliseconds: 20),
      ).check(),
      throwsA(
        isA<HealthCheckException>().having(
          (e) => e.message,
          'message',
          contains('délai'),
        ),
      ),
    );
  });

  for (final body in [
    <String, Object>{'status': 'degraded', 'service': 's', 'version': 'v'},
    <String, Object>{'status': 'ok'},
    <String, Object>{'status': 'ok', 'service': 1, 'version': 'v'},
  ]) {
    test('rejette une réponse invalide : $body', () {
      expect(
        repo((_) async => json(body)).check(),
        throwsA(isA<HealthCheckException>()),
      );
    });
  }

  test('rejette un corps qui n\'est pas du JSON', () {
    expect(
      repo((_) async => http.Response('<html>proxy</html>', 200)).check(),
      throwsA(isA<HealthCheckException>()),
    );
  });
}
