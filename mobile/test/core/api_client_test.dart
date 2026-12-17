import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:toppos/core/network/api_client.dart';

import '../support/fake_api.dart';

void main() {
  test('ajoute le jeton, et ne renvoie jamais de champ tenant', () async {
    final api = FakeApi((r, i) => jsonResponse(200, {'ok': true}));
    final client = ApiClient(client: api.client, baseUrl: 'http://x/api/v1')
      ..accessToken = 'tok';
    await client.send('POST', '/things', body: {'name': 'a'});
    expect(api.requests.single.headers['Authorization'], 'Bearer tok');
    expect(api.requests.single.body, isNot(contains('tenant')));
  });

  test(
    'sur 401 : un seul renouvellement puis rejeu avec le nouveau jeton',
    () async {
      final api = FakeApi(
        (r, i) => r.headers['Authorization'] == 'Bearer new'
            ? jsonResponse(200, {'ok': true})
            : jsonResponse(401, errorJson(401, 'unauthorized')),
      );
      final client = ApiClient(client: api.client, baseUrl: 'http://x/api/v1')
        ..accessToken = 'old';
      var renewals = 0;
      client.onUnauthorized = () async {
        renewals++;
        client.accessToken = 'new';
        return 'new';
      };
      final result = await client.send('GET', '/me');
      expect(result, {'ok': true});
      expect(renewals, 1);
      expect(api.requests, hasLength(2));
    },
  );

  test('401 persistant après renouvellement : erreur, pas de boucle', () async {
    final api = FakeApi((r, i) => jsonResponse(401, errorJson(401, 'x')));
    final client = ApiClient(client: api.client, baseUrl: 'http://x/api/v1');
    var renewals = 0;
    client.onUnauthorized = () async {
      renewals++;
      return 'again';
    };
    await expectLater(
      client.send('GET', '/me'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)),
    );
    expect(renewals, 1);
    expect(api.requests, hasLength(2));
  });

  test(
    "n'essaie pas de renouveler une requête non authentifiée (login)",
    () async {
      final api = FakeApi(
        (r, i) => jsonResponse(401, errorJson(401, 'invalid_credentials')),
      );
      final client = ApiClient(client: api.client, baseUrl: 'http://x/api/v1');
      var renewals = 0;
      client.onUnauthorized = () async {
        renewals++;
        return null;
      };
      await expectLater(
        client.send('POST', '/auth/login', authenticated: false, body: {}),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            'invalid_credentials',
          ),
        ),
      );
      expect(renewals, 0);
    },
  );

  test("n'expose jamais le message brut du serveur", () async {
    final api = FakeApi(
      (r, i) => jsonResponse(500, errorJson(500, 'internal_error')),
    );
    final client = ApiClient(client: api.client, baseUrl: 'http://x/api/v1');
    try {
      await client.send('GET', '/x');
      fail('doit échouer');
    } on ApiException catch (e) {
      expect(e.message, isNot(contains('secret interne')));
    }
  });

  test('erreur réseau : statusCode 0 et message utilisateur', () async {
    final client = ApiClient(
      client: MockClient((_) async => throw http.ClientException('boom')),
      baseUrl: 'http://x/api/v1',
    );
    await expectLater(
      client.send('GET', '/x'),
      throwsA(isA<ApiException>().having((e) => e.isNetwork, 'network', true)),
    );
  });
}
