import '../../../core/network/api_client.dart';
import '../domain/report_models.dart';

class ReportsRepository {
  ReportsRepository(this._api);

  final ApiClient _api;

  Future<DashboardData> dashboard() async =>
      DashboardData.fromJson((await _api.send('GET', '/reports/dashboard'))!);

  Future<List<AppAlert>> alerts() async {
    final j = await _api.send('GET', '/notifications');
    return [
      for (final a in j!['items'] as List<dynamic>)
        AppAlert.fromJson(a as Map<String, dynamic>),
    ];
  }

  Future<ReportTable> report(String path) async =>
      ReportTable.fromJson((await _api.send('GET', path))!);

  /// Le même rapport en XLSX ou PDF (octets).
  Future<List<int>> binary(String path, String format) => _api.getBytes(
    '$path${path.contains('?') ? '&' : '?'}format=$format',
    format == 'pdf'
        ? 'application/pdf'
        : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  );

  /// Le même rapport au format CSV (même permission, mêmes chiffres).
  Future<String> csv(String path) =>
      _api.getText('$path${path.contains('?') ? '&' : '?'}format=csv');

  Future<List<AuditEntry>> audit({int page = 1}) async {
    final j = await _api.send('GET', '/audit-logs?pageSize=50&page=$page');
    return [
      for (final a in j!['items'] as List<dynamic>)
        AuditEntry.fromJson(a as Map<String, dynamic>),
    ];
  }

  Future<BusinessSettings> settings() async =>
      BusinessSettings.fromJson((await _api.send('GET', '/business'))!);

  Future<BusinessSettings> saveSettings({
    required int version,
    required String name,
    required String tradeName,
    required String timezone,
  }) async => BusinessSettings.fromJson(
    (await _api.send(
      'PATCH',
      '/business',
      body: {
        'version': version,
        'name': name.trim(),
        if (tradeName.trim().isNotEmpty) 'tradeName': tradeName.trim(),
        'timezone': timezone.trim(),
      },
    ))!,
  );
}
