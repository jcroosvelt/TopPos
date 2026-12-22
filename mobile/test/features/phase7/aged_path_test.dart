import 'package:flutter_test/flutter_test.dart';
import 'package:toppos/features/reports/presentation/reports_providers.dart';

void main() {
  test('balance âgée : kind sans période', () {
    final def = reportDefs.firstWhere((d) => d.id == 'aged');
    final sel = ReportSelection(def, 'suppliers', 30);
    expect(sel.path, '/reports/aged-debts?kind=suppliers');
  });
}
