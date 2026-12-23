import '../../license/license_info.dart';

/// Profil de l'utilisateur connecté tel que renvoyé par l'API.
class UserProfile {
  const UserProfile({
    required this.userId,
    required this.email,
    required this.fullName,
    required this.tenantId,
    required this.roleCode,
    required this.branchId,
    required this.permissions,
    required this.mustChangePassword,
    this.license,
  });

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    final user = json['user'] as Map<String, dynamic>;
    final role = json['role'] as Map<String, dynamic>;
    return UserProfile(
      userId: user['id'] as String,
      email: user['email'] as String,
      fullName: user['fullName'] as String,
      tenantId: json['tenantId'] as String,
      roleCode: role['code'] as String,
      branchId: json['branchId'] as String?,
      permissions: {
        for (final p in json['permissions'] as List<dynamic>) p as String,
      },
      mustChangePassword: json['mustChangePassword'] as bool,
      license: json['license'] is Map<String, dynamic>
          ? LicenseInfo.fromJson(json['license'] as Map<String, dynamic>)
          : null,
    );
  }

  /// Même forme que la réponse de l'API (cache du profil pour la reprise hors ligne).
  Map<String, dynamic> toJson() => {
    'user': {'id': userId, 'email': email, 'fullName': fullName},
    'tenantId': tenantId,
    'role': {'id': roleCode, 'code': roleCode},
    'branchId': branchId,
    'permissions': permissions.toList(),
    'mustChangePassword': mustChangePassword,
    if (license != null) 'license': license!.toJson(),
  };

  final String userId;
  final String email;
  final String fullName;
  final String tenantId;
  final String roleCode;
  final String? branchId;
  final Set<String> permissions;
  final bool mustChangePassword;

  /// Dernière licence validée par le serveur (absente d'un ancien cache).
  final LicenseInfo? license;

  String get roleLabel => switch (roleCode) {
    'owner' => 'Propriétaire',
    'admin' => 'Administrateur',
    'manager' => 'Manager',
    'cashier' => 'Caissier',
    'storekeeper' => 'Magasinier',
    'accountant' => 'Comptable',
    'waiter' => 'Serveur',
    _ => 'Rôle personnalisé',
  };

  /// L'interface masque ce qui est interdit, mais seul le serveur fait foi.
  bool can(String permission) => permissions.contains(permission);

  UserProfile copyWith({bool? mustChangePassword}) => UserProfile(
    userId: userId,
    email: email,
    fullName: fullName,
    tenantId: tenantId,
    roleCode: roleCode,
    branchId: branchId,
    permissions: permissions,
    mustChangePassword: mustChangePassword ?? this.mustChangePassword,
    license: license,
  );
}

/// Réponse de connexion ou de renouvellement.
class SessionTokens {
  const SessionTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.deviceId,
    required this.profile,
  });

  factory SessionTokens.fromJson(Map<String, dynamic> json) => SessionTokens(
    accessToken: json['accessToken'] as String,
    refreshToken: json['refreshToken'] as String,
    deviceId: json['deviceId'] as String?,
    profile: UserProfile.fromJson(json['profile'] as Map<String, dynamic>),
  );

  final String accessToken;
  final String refreshToken;
  final String? deviceId;
  final UserProfile profile;
}

/// Description de l'appareil envoyée à la connexion (l'identifiant est attribué par le serveur).
class DeviceInfo {
  const DeviceInfo({required this.name, required this.platform});

  final String name;

  /// `android` ou `web`.
  final String platform;
}
