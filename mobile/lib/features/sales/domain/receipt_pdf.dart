import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/format/amount.dart';
import 'sales_models.dart';

String _a(String raw) => showAmount(raw).replaceAll('\u202F', ' ');

/// Ticket de caisse au format rouleau 80 mm, généré **localement** à partir du reçu
/// (donc imprimable hors ligne, y compris pour une vente pas encore synchronisée).
/// Police Roboto embarquée (assets/fonts) pour les accents français.
Future<Uint8List> buildReceiptPdf(Receipt r) async {
  final regular = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Roboto-Regular.ttf'),
  );
  final boldFont = pw.Font.ttf(
    await rootBundle.load('assets/fonts/Roboto-Bold.ttf'),
  );
  final doc = pw.Document(
    title: 'Reçu ${r.number}',
    author: r.businessName,
    theme: pw.ThemeData.withFont(base: regular, bold: boldFont),
  );
  const base = pw.TextStyle(fontSize: 9);
  final bold = pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold);
  pw.Widget row(String a, String b, {bool strong = false}) => pw.Row(
    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
    children: [
      pw.Text(a, style: strong ? bold : base),
      pw.Text(b, style: strong ? bold : base),
    ],
  );
  final date = r.createdAt.toLocal().toString().substring(0, 16);
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.roll80.copyWith(
        marginLeft: 6 * PdfPageFormat.mm,
        marginRight: 6 * PdfPageFormat.mm,
        marginTop: 6 * PdfPageFormat.mm,
        marginBottom: 6 * PdfPageFormat.mm,
      ),
      build: (_) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.Center(
            child: pw.Text(
              r.businessName,
              style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
            ),
          ),
          pw.Center(child: pw.Text(r.branchName, style: base)),
          pw.Center(child: pw.Text('${r.number} - $date', style: base)),
          pw.Center(child: pw.Text('Caissier : ${r.cashierName}', style: base)),
          if (r.isLocal)
            pw.Center(
              child: pw.Text('Vente non encore synchronisée', style: bold),
            ),
          if (r.isVoided)
            pw.Center(
              child: pw.Text(
                'VENTE ANNULÉE ${r.voidReason ?? ''}',
                style: bold,
              ),
            ),
          pw.Divider(),
          for (final l in r.lines) ...[
            pw.Text(l.name, style: base),
            row('  ${l.quantity} x ${_a(l.unitPrice)}', _a(l.lineTotal)),
          ],
          pw.Divider(),
          row('Sous-total', _a(r.subtotal)),
          row('Remises', _a(r.discountTotal)),
          row('Taxes', _a(r.taxTotal)),
          row('TOTAL ${r.currency}', _a(r.total), strong: true),
          pw.Divider(),
          for (final p in r.payments) row(p.name, _a(p.amount)),
          row('Monnaie rendue', _a(r.changeGiven)),
          if (r.hasCredit) ...[
            row('À crédit', _a(r.creditAmount), strong: true),
            if (r.customerName != null) row('Client', r.customerName!),
          ],
          pw.SizedBox(height: 8),
          pw.Center(child: pw.Text('Merci de votre visite', style: base)),
        ],
      ),
    ),
  );
  return doc.save();
}
