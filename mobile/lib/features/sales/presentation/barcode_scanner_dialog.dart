import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Ouvre la caméra et renvoie le premier code-barres lu (null si annulé ou caméra refusée).
Future<String?> scanBarcode(BuildContext context) => showDialog<String>(
  context: context,
  builder: (_) => const _ScannerDialog(),
);

class _ScannerDialog extends StatefulWidget {
  const _ScannerDialog();

  @override
  State<_ScannerDialog> createState() => _ScannerDialogState();
}

class _ScannerDialogState extends State<_ScannerDialog> {
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Scanner un code-barres'),
    content: SizedBox(
      width: 320,
      height: 320,
      child: MobileScanner(
        controller: _controller,
        onDetect: (capture) {
          if (_done) return;
          for (final b in capture.barcodes) {
            final v = b.rawValue;
            if (v != null && v.isNotEmpty) {
              _done = true;
              Navigator.pop(context, v);
              return;
            }
          }
        },
        errorBuilder: (context, error, _) => const Center(
          child: Text(
            'Caméra indisponible ou refusée. Saisissez le code à la main.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
    ],
  );
}
