/// État de licence tel que validé par le SERVEUR lors de la dernière connexion/renouvellement.
/// L'application n'en décide jamais seule : elle ne fait que mémoriser la dernière réponse du
/// serveur pour appliquer la tolérance hors ligne (limitée, fixée par l'éditeur).
class LicenseInfo {
  const LicenseInfo({
    required this.state,
    required this.valid,
    required this.expiresAt,
    required this.offlineGraceHours,
    required this.validatedAt,
    this.receivedAt,
    this.modules = const [],
    this.maxBranches,
    this.maxDevices,
    this.maxUsers,
  });

  factory LicenseInfo.fromJson(Map<String, dynamic> json) {
    final limits = (json['limits'] as Map<String, dynamic>?) ?? const {};
    return LicenseInfo(
      state: json['state'] as String? ?? 'none',
      valid: json['valid'] as bool? ?? false,
      expiresAt: _date(json['expiresAt']),
      offlineGraceHours: (json['offlineGraceHours'] as num?)?.toInt() ?? 72,
      validatedAt: _date(json['validatedAt']) ?? DateTime.now().toUtc(),
      // Date locale de réception : à la lecture d'un cache, on conserve celle d'origine.
      receivedAt: _date(json['receivedAt']) ?? DateTime.now().toUtc(),
      modules: [for (final m in (json['modules'] as List? ?? const [])) '$m'],
      maxBranches: (limits['maxBranches'] as num?)?.toInt(),
      maxDevices: (limits['maxDevices'] as num?)?.toInt(),
      maxUsers: (limits['maxUsers'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
    'state': state,
    'valid': valid,
    'expiresAt': expiresAt?.toUtc().toIso8601String(),
    'offlineGraceHours': offlineGraceHours,
    'validatedAt': validatedAt.toUtc().toIso8601String(),
    'receivedAt': receivedAt?.toUtc().toIso8601String(),
    'modules': modules,
    'limits': {
      'maxBranches': maxBranches,
      'maxDevices': maxDevices,
      'maxUsers': maxUsers,
    },
  };

  static DateTime? _date(Object? v) =>
      v is String ? DateTime.tryParse(v)?.toUtc() : null;

  final String state;
  final bool valid;
  final DateTime? expiresAt;
  final int offlineGraceHours;

  /// Horodatage SERVEUR de la dernière validation (pas l'horloge de l'appareil).
  final DateTime validatedAt;

  /// Horloge de l'appareil au moment de la réponse du serveur (détection d'un recul d'horloge).
  final DateTime? receivedAt;
  final List<String> modules;
  final int? maxBranches;
  final int? maxDevices;
  final int? maxUsers;

  bool hasModule(String code) => modules.contains(code);

  /// Fin de la tolérance hors ligne : sans nouvelle validation du serveur avant cette date,
  /// l'encaissement est suspendu. Plafonnée à l'échéance de la licence + la même tolérance.
  DateTime get offlineDeadline {
    final grace = Duration(hours: offlineGraceHours);
    var deadline = validatedAt.add(grace);
    final exp = expiresAt;
    if (exp != null && exp.add(grace).isBefore(deadline)) {
      deadline = exp.add(grace);
    }
    return deadline;
  }

  LicenseGate gate(DateTime now) {
    if (!valid) return LicenseGate.locked;
    // Horloge reculée sous la date de réception : on ne peut pas mesurer la tolérance → bloqué
    // jusqu'à une nouvelle validation par le serveur (marge de 5 min pour les dérives normales).
    final rx = receivedAt;
    if (rx != null &&
        now.toUtc().isBefore(rx.subtract(const Duration(minutes: 5)))) {
      return LicenseGate.locked;
    }
    if (now.toUtc().isAfter(offlineDeadline)) return LicenseGate.locked;
    final exp = expiresAt;
    if (exp != null && now.toUtc().isAfter(exp)) return LicenseGate.grace;
    if (exp != null && exp.difference(now.toUtc()).inDays < 14) {
      return LicenseGate.expiringSoon;
    }
    return LicenseGate.ok;
  }
}

enum LicenseGate {
  /// Tout est normal.
  ok,

  /// Échéance proche (moins de 14 jours) : avertir, ne rien bloquer.
  expiringSoon,

  /// Échéance dépassée mais tolérance en cours : avertir fortement, ne rien bloquer.
  grace,

  /// Plus de validation serveur dans la tolérance (ou licence non valide) : encaissement suspendu.
  locked,
}

String licenseGateMessage(LicenseInfo l, LicenseGate g) {
  switch (g) {
    case LicenseGate.ok:
      return '';
    case LicenseGate.expiringSoon:
      return 'Votre licence expire bientôt. Contactez votre revendeur TopPos pour la renouveler.';
    case LicenseGate.grace:
      return 'Votre licence est arrivée à échéance : la tolérance hors ligne est en cours. Renouvelez-la sans attendre.';
    case LicenseGate.locked:
      return l.valid
          ? "Connectez l'appareil à Internet : la tolérance hors ligne de ${l.offlineGraceHours} h est dépassée (ou l'horloge de l'appareil est incohérente), l'encaissement est suspendu."
          : 'Licence non valide. Contactez votre revendeur TopPos.';
  }
}
