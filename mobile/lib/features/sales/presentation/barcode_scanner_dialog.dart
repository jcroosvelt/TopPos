import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Ouvre la caméra et renvoie le premier code-barres lu (null si annulé ou caméra refusée).
Future<String?> scanBarcode(BuildContext context) => showDialog<String>(
  context: context,
  builder: (_) => const _ScannerDialog(),
);

/// Scan rapide : la caméra reste ouverte et chaque code lu est traité par [onCode], dont le
/// message s'affiche sous l'image. Le même code n'est repris qu'après 2 secondes.
Future<void> scanContinuously(
  BuildContext context,
  Future<String> Function(String code) onCode,
) => showDialog<void>(
  context: context,
  builder: (_) => _ScannerDialog(onCode: onCode),
);

class _ScannerDialog extends StatefulWidget {
  const _ScannerDialog({this.onCode});

  final Future<String> Function(String code)? onCode;

  @override
  State<_ScannerDialog> createState() => _ScannerDialogState();
}

class _ScannerDialogState extends State<_ScannerDialog> {
  late final _controller = MobileScannerController(
    detectionSpeed: widget.onCode == null
        ? DetectionSpeed.noDuplicates
        : DetectionSpeed.normal,
  );
  bool _done = false;
  String? _message;
  String? _last;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _continuous(String code) async {
    final now = DateTime.now();
    if (code == _last && now.difference(_lastAt).inSeconds < 2) return;
    _last = code;
    _lastAt = now;
    _done = true; // un code à la fois
    try {
      final m = await widget.onCode!(code);
      if (mounted) setState(() => _message = m);
    } finally {
      _lastAt = DateTime.now();
      _done = false;
    }
  }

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
      height: 360,
      child: Column(
        children: [
          Expanded(
            child: MobileScanner(
              controller: _controller,
              onDetect: (capture) {
                if (_done) return;
                for (final b in capture.barcodes) {
                  final v = b.rawValue;
                  if (v != null && v.isNotEmpty) {
                    if (widget.onCode != null) {
                      _continuous(v);
                      return;
                    }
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
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_message!, textAlign: TextAlign.center),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.onCode == null ? 'Annuler' : 'Terminer'),
      ),
    ],
  );
}
