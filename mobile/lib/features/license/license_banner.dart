import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/presentation/auth_controller.dart';
import 'license_info.dart';

/// Licence du profil connecté (null si inconnue : ancien cache ou serveur antérieur).
LicenseInfo? licenseOf(WidgetRef ref) {
  final auth = ref.watch(authControllerProvider);
  return auth is Authenticated ? auth.profile.license : null;
}

/// Vrai si la tolérance hors ligne est dépassée ou la licence non valide : plus d'encaissement.
bool saleLockedByLicense(WidgetRef ref) {
  final l = licenseOf(ref);
  return l != null && l.gate(DateTime.now()) == LicenseGate.locked;
}

/// Bandeau d'information sur la licence (échéance proche, tolérance en cours, blocage).
class LicenseBanner extends ConsumerWidget {
  const LicenseBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = licenseOf(ref);
    if (l == null) return const SizedBox.shrink();
    final gate = l.gate(DateTime.now());
    if (gate == LicenseGate.ok) return const SizedBox.shrink();
    final blocking = gate == LicenseGate.locked;
    return Card(
      key: const Key('license-banner'),
      color: blocking ? const Color(0xFFFDECEA) : const Color(0xFFFFF4E5),
      child: ListTile(
        leading: Icon(
          blocking ? Icons.lock_outline : Icons.warning_amber_rounded,
          color: blocking ? const Color(0xFFB3261E) : const Color(0xFF9A5B00),
        ),
        title: Text(licenseGateMessage(l, gate)),
      ),
    );
  }
}
