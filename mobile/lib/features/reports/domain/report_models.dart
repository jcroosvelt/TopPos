/// Colonne d'un rapport. `type` : text | money | quantity | integer.
class ReportColumn {
  const ReportColumn({
    required this.key,
    required this.label,
    required this.type,
  });

  factory ReportColumn.fromJson(Map<String, dynamic> j) => ReportColumn(
    key: j['key'] as String,
    label: j['label'] as String,
    type: j['type'] as String,
  );

  final String key;
  final String label;
  final String type;
  bool get numeric => type != 'text';
}

/// Rapport générique renvoyé par l'API : colonnes, lignes, totaux, notes de définition.
class ReportTable {
  const ReportTable({
    required this.title,
    required this.currency,
    required this.columns,
    required this.rows,
    required this.totals,
    required this.truncated,
    required this.notes,
  });

  factory ReportTable.fromJson(Map<String, dynamic> j) => ReportTable(
    title: j['title'] as String,
    currency: j['currency'] as String,
    columns: [
      for (final c in j['columns'] as List<dynamic>)
        ReportColumn.fromJson(c as Map<String, dynamic>),
    ],
    rows: [
      for (final r in j['rows'] as List<dynamic>) r as Map<String, dynamic>,
    ],
    totals: (j['totals'] as Map<String, dynamic>?) ?? const {},
    truncated: j['truncated'] as bool? ?? false,
    notes: [for (final n in j['notes'] as List<dynamic>? ?? []) n as String],
  );

  final String title;
  final String currency;
  final List<ReportColumn> columns;
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> totals;
  final bool truncated;
  final List<String> notes;
}

class DayPoint {
  const DayPoint(this.day, this.count, this.total);
  final String day;
  final int count;
  final String total;
}

class DashboardData {
  const DashboardData({
    required this.currency,
    required this.date,
    required this.salesCount,
    required this.salesTotal,
    required this.returnsTotal,
    required this.expensesTotal,
    required this.receivables,
    required this.payables,
    required this.lowStockCount,
    required this.openCashSessions,
    required this.last7Days,
    required this.topProducts,
  });

  factory DashboardData.fromJson(Map<String, dynamic> j) => DashboardData(
    currency: j['currency'] as String,
    date: j['date'] as String,
    salesCount: (j['salesCount'] as num).toInt(),
    salesTotal: j['salesTotal'] as String,
    returnsTotal: j['returnsTotal'] as String,
    expensesTotal: j['expensesTotal'] as String,
    receivables: j['receivables'] as String,
    payables: j['payables'] as String,
    lowStockCount: (j['lowStockCount'] as num).toInt(),
    openCashSessions: (j['openCashSessions'] as num).toInt(),
    last7Days: [
      for (final d in j['last7Days'] as List<dynamic>)
        DayPoint(
          (d as Map<String, dynamic>)['day'] as String,
          (d['count'] as num).toInt(),
          d['total'] as String,
        ),
    ],
    topProducts: [
      for (final t in j['topProducts'] as List<dynamic>)
        TopProduct(
          (t as Map<String, dynamic>)['label'] as String,
          t['quantity'] as String,
          t['netExTax'] as String,
        ),
    ],
  );

  final String currency;
  final String date;
  final int salesCount;
  final String salesTotal;
  final String returnsTotal;
  final String expensesTotal;
  final String receivables;
  final String payables;
  final int lowStockCount;
  final int openCashSessions;
  final List<DayPoint> last7Days;
  final List<TopProduct> topProducts;
}

class TopProduct {
  const TopProduct(this.label, this.quantity, this.netExTax);
  final String label;
  final String quantity;
  final String netExTax;
}

class AppAlert {
  const AppAlert(this.code, this.severity, this.message);
  factory AppAlert.fromJson(Map<String, dynamic> j) => AppAlert(
    j['code'] as String,
    j['severity'] as String,
    j['message'] as String,
  );
  final String code;
  final String severity;
  final String message;
}

class AuditEntry {
  const AuditEntry({
    required this.id,
    required this.action,
    required this.entityType,
    required this.entityId,
    required this.actorUserId,
    required this.createdAt,
  });

  factory AuditEntry.fromJson(Map<String, dynamic> j) => AuditEntry(
    id: j['id'] as String,
    action: j['action'] as String,
    entityType: j['entityType'] as String,
    entityId: j['entityId'] as String?,
    actorUserId: j['actorUserId'] as String?,
    createdAt: j['createdAt'] as String,
  );

  final String id;
  final String action;
  final String entityType;
  final String? entityId;
  final String? actorUserId;
  final String createdAt;
}

class BusinessSettings {
  const BusinessSettings({
    required this.name,
    required this.tradeName,
    required this.baseCurrency,
    required this.timezone,
    required this.locale,
    required this.version,
  });

  factory BusinessSettings.fromJson(Map<String, dynamic> j) => BusinessSettings(
    name: j['name'] as String,
    tradeName: j['tradeName'] as String?,
    baseCurrency: j['baseCurrency'] as String,
    timezone: j['timezone'] as String,
    locale: j['locale'] as String,
    version: (j['version'] as num).toInt(),
  );

  final String name;
  final String? tradeName;
  final String baseCurrency;
  final String timezone;
  final String locale;
  final int version;
}
