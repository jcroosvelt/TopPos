import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Faux serveur HTTP : enregistre les requêtes et répond via un routeur de test.
class FakeApi {
  FakeApi(this.handler);

  final http.Response Function(http.Request request, int callIndex) handler;
  final List<http.Request> requests = [];

  late final http.Client client = MockClient((request) async {
    requests.add(request);
    return handler(request, requests.length - 1);
  });

  int count(String method, String path) => requests
      .where((r) => r.method == method && r.url.path.endsWith(path))
      .length;
}

http.Response jsonResponse(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, dynamic> profileJson({
  bool mustChange = false,
  List<String> permissions = const ['sales.view', 'sales.create'],
  String role = 'cashier',
}) => {
  'user': {'id': 'u1', 'email': 'jean@acme.test', 'fullName': 'Jean Caissier'},
  'tenantId': 't1',
  'role': {'id': 'r1', 'code': role},
  'branchId': null,
  'permissions': permissions,
  'mustChangePassword': mustChange,
};

Map<String, dynamic> sessionJson({
  String access = 'access-1',
  String refresh = 'refresh-1',
  bool mustChange = false,
}) => {
  'accessToken': access,
  'refreshToken': refresh,
  'tokenType': 'Bearer',
  'expiresIn': 900,
  'deviceId': 'device-1',
  'profile': profileJson(mustChange: mustChange),
};

Map<String, dynamic> errorJson(int status, String code) => {
  'error': {'code': code, 'message': 'secret interne', 'statusCode': status},
};
