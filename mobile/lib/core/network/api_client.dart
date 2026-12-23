import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Erreur API normalisée. `message` est destiné à l'utilisateur (aucun détail interne).
class ApiException implements Exception {
  const ApiException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.licenseState,
  });

  /// 0 = pas de réponse du serveur (réseau, délai).
  final int statusCode;
  final String code;
  final String message;

  /// État de licence renvoyé avec une erreur `license_inactive`.
  final String? licenseState;

  bool get isNetwork => statusCode == 0;

  @override
  String toString() => 'ApiException($statusCode, $code)';
}

/// Client HTTP de l'API : ajoute le jeton d'accès et, sur un 401, tente UN SEUL
/// renouvellement puis rejoue la requête. Le tenant n'est jamais envoyé : il vient du jeton.
class ApiClient {
  ApiClient({
    required this._client,
    required this._baseUrl,
    this.timeout = const Duration(seconds: 15),
  });

  final http.Client _client;
  final String _baseUrl;
  final Duration timeout;

  String? accessToken;

  /// Appelé sur un 401 ; renvoie le nouveau jeton d'accès, ou null si la session est perdue.
  Future<String?> Function()? onUnauthorized;

  Future<Map<String, dynamic>?> send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = true,
    Map<String, String>? headers,
  }) async {
    var response = await _once(method, path, body, authenticated, headers);
    if (response.statusCode == 401 && authenticated && onUnauthorized != null) {
      final renewed = await onUnauthorized!();
      if (renewed != null) {
        response = await _once(method, path, body, authenticated, headers);
      }
    }
    return _decode(response);
  }

  /// GET binaire (export XLSX/PDF) : mêmes authentification et gestion d'erreurs.
  Future<List<int>> getBytes(String path, String accept) async {
    var response = await _once('GET', path, null, true, {'Accept': accept});
    if (response.statusCode == 401 && onUnauthorized != null) {
      final renewed = await onUnauthorized!();
      if (renewed != null) {
        response = await _once('GET', path, null, true, {'Accept': accept});
      }
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response.bodyBytes;
    }
    _decode(response);
    throw ApiException(
      statusCode: response.statusCode,
      code: 'http_${response.statusCode}',
      message: 'Erreur du serveur.',
    );
  }

  /// GET renvoyant le corps brut (export CSV). Même authentification et même gestion d'erreurs.
  Future<String> getText(String path) async {
    var response = await _once('GET', path, null, true, {'Accept': 'text/csv'});
    if (response.statusCode == 401 && onUnauthorized != null) {
      final renewed = await onUnauthorized!();
      if (renewed != null) {
        response = await _once('GET', path, null, true, {'Accept': 'text/csv'});
      }
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return utf8.decode(response.bodyBytes);
    }
    _decode(response); // lève l'ApiException adaptée
    throw ApiException(
      statusCode: response.statusCode,
      code: 'http_${response.statusCode}',
      message: 'Erreur du serveur.',
    );
  }

  Future<http.Response> _once(
    String method,
    String path,
    Map<String, dynamic>? body,
    bool authenticated,
    Map<String, String>? headers,
  ) async {
    final request = http.Request(method, Uri.parse('$_baseUrl$path'))
      ..headers['Accept'] = 'application/json';
    if (headers != null) request.headers.addAll(headers);
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    if (authenticated && accessToken != null) {
      request.headers['Authorization'] = 'Bearer $accessToken';
    }
    try {
      final streamed = await _client.send(request).timeout(timeout);
      return await http.Response.fromStream(streamed);
    } on TimeoutException {
      throw const ApiException(
        statusCode: 0,
        code: 'timeout',
        message: 'Le serveur ne répond pas. Vérifiez votre connexion.',
      );
    } on http.ClientException {
      throw const ApiException(
        statusCode: 0,
        code: 'network',
        message: 'Serveur injoignable. Vérifiez votre connexion.',
      );
    }
  }

  Map<String, dynamic>? _decode(http.Response response) {
    final text = utf8.decode(response.bodyBytes);
    Map<String, dynamic>? json;
    if (text.isNotEmpty) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) {
          json = decoded;
        } else if (decoded is List) {
          json = {'items': decoded}; // réponses de type liste
        }
      } on FormatException {
        json = null;
      }
    }
    if (response.statusCode >= 200 && response.statusCode < 300) return json;

    final error = json?['error'];
    final code = error is Map && error['code'] is String
        ? error['code'] as String
        : 'http_${response.statusCode}';
    throw ApiException(
      statusCode: response.statusCode,
      code: code,
      message: code == 'license_inactive'
          ? _licenseMessage(
              error is Map ? error['licenseState'] as String? : null,
            )
          : _messageFor(code, response.statusCode),
      licenseState: error is Map ? error['licenseState'] as String? : null,
    );
  }

  static String _licenseMessage(String? state) {
    switch (state) {
      case 'expired':
        return 'La licence a expiré. Contactez votre revendeur TopPos.';
      case 'suspended':
        return 'La licence est suspendue. Contactez votre revendeur TopPos.';
      case 'revoked':
        return 'La licence a été révoquée. Contactez votre revendeur TopPos.';
      case 'installation_suspended':
        return "L'installation est suspendue. Contactez votre revendeur TopPos.";
      case 'draft':
      case 'none':
      case 'installation_inactive':
      case 'not_started':
        return "Cette installation n'est pas encore activée par l'éditeur.";
      default:
        return 'Licence non valide. Contactez votre revendeur TopPos.';
    }
  }

  /// Messages fixes (jamais le texte brut du serveur) : pas de fuite, et traduits.
  static String _messageFor(String code, int status) {
    switch (code) {
      case 'license_limit_reached':
        return 'Limite de votre contrat atteinte. Contactez votre revendeur TopPos.';
      case 'module_disabled':
        return "Cette fonction n'est pas incluse dans votre contrat.";
      case 'invalid_credentials':
        return 'Entreprise, e-mail ou mot de passe incorrect.';
      case 'account_locked':
        return 'Compte temporairement verrouillé après trop de tentatives. Réessayez plus tard.';
      case 'device_revoked':
        return 'Cet appareil a été révoqué. Contactez un administrateur.';
      case 'too_many_requests':
        return 'Trop de tentatives. Patientez un instant puis réessayez.';
      case 'password_change_required':
        return 'Vous devez changer votre mot de passe.';
      case 'email_taken':
        return 'Cet e-mail est déjà utilisé.';
      case 'cannot_modify_self':
        return 'Vous ne pouvez pas modifier votre propre accès.';
      case 'last_owner':
        return "L'entreprise doit garder au moins un propriétaire actif.";
      case 'privilege_escalation':
        return 'Vous ne pouvez pas accorder plus de droits que les vôtres.';
      case 'role_exists':
        return 'Un rôle similaire existe déjà.';
      case 'role_in_use':
        return 'Ce rôle est encore attribué à des employés.';
      case 'role_immutable':
        return 'Ce rôle ne peut pas être modifié.';
      case 'branch_code_taken':
        return 'Ce code de succursale existe déjà.';
      case 'server_busy':
        return 'Serveur momentanément surchargé. Réessayez dans un instant.';
      case 'invalid_characters':
        return 'Le texte contient des caractères non autorisés.';
      case 'weak_password':
        return 'Mot de passe trop faible.';
      case 'invalid_current_password':
        return 'Le mot de passe actuel est incorrect.';
      case 'sku_taken':
        return 'Ce SKU est déjà utilisé.';
      case 'barcode_taken':
        return 'Ce code-barres est déjà utilisé.';
      case 'insufficient_stock':
        return 'Stock insuffisant pour cette sortie.';
      case 'initial_stock_exists':
        return 'Le stock initial a déjà été saisi pour cet article.';
      case 'stock_not_tracked':
        return 'Le suivi de stock est désactivé pour ce produit.';
      case 'quantity_must_be_integer':
        return 'Cette unité n\'accepte pas de quantité décimale.';
      case 'no_open_session':
        return "Ouvrez d'abord votre caisse.";
      case 'session_already_open':
        return 'Une caisse est déjà ouverte pour vous sur cette succursale.';
      case 'session_closed':
        return 'La caisse de cette vente est clôturée.';
      case 'insufficient_cash':
        return 'Espèces insuffisantes en caisse.';
      case 'payment_insufficient':
        return 'Le montant encaissé est insuffisant.';
      case 'change_requires_cash':
        return 'La monnaie ne peut être rendue que sur un paiement en espèces.';
      case 'amount_precision':
      case 'invalid_amount':
        return 'Montant invalide (2 décimales maximum).';
      case 'sale_already_voided':
        return 'Cette vente est déjà annulée.';
      case 'sale_has_returns':
        return 'Une vente avec retours ne peut pas être annulée.';
      case 'idempotency_conflict':
        return 'Cette vente a déjà été enregistrée avec un contenu différent.';
      case 'branch_forbidden':
        return 'Accès refusé à cette succursale.';
      case 'credit_limit_exceeded':
        return 'Limite de crédit du client dépassée.';
      case 'credit_not_allowed':
        return "Ce client n'a aucun crédit autorisé.";
      case 'customer_required':
        return 'Choisissez un client pour une vente à crédit.';
      case 'customer_inactive':
        return 'Ce client est désactivé.';
      case 'credit_sale_return_unsupported':
        return "Le retour sur une vente à crédit n'est pas encore pris en charge : annulez la vente.";
      case 'return_exceeds_sold':
        return 'La quantité retournée dépasse la quantité vendue (retours précédents inclus).';
      case 'refund_exceeds_paid':
        return 'Le remboursement dépasse le montant encaissé.';
      case 'sale_voided':
        return 'Cette vente est annulée.';
      case 'discount_too_high':
        return 'La remise dépasse le montant de la ligne.';
      case 'permission_denied':
        return "Vous n'avez pas le droit d'effectuer cette action.";
      case 'payment_exceeds_balance':
        return 'Le règlement dépasse le solde dû par le client.';
      case 'payment_exceeds_due':
      case 'payment_exceeds_total':
        return 'Le paiement dépasse le reste dû.';
      case 'nothing_due':
        return 'Rien à régler : le solde est déjà nul.';
      case 'account_required':
        return 'Choisissez le compte de trésorerie.';
      case 'account_inactive':
        return 'Ce compte est désactivé.';
      case 'expense_already_voided':
        return 'Cette dépense est déjà annulée.';
      case 'duplicate_item':
        return 'Un article ne peut figurer qu’une fois par achat.';
      case 'plu_taken':
        return 'Ce code balance est déjà attribué.';
      case 'aisle_code_taken':
        return 'Ce code de rayon existe déjà.';
      case 'decimal_unit_required':
        return 'Choisissez d’abord une unité décimale (kg, m, m²) pour ce produit.';
      case 'lot_required':
        return 'Indiquez le numéro de lot et la date de péremption.';
      case 'lots_not_tracked':
        return 'Ce produit n’est pas suivi par lots.';
      case 'lot_quantity_mismatch':
        return 'La somme des lots diffère de la quantité.';
      case 'lot_expired':
        return 'Lot déjà périmé : réception refusée.';
      case 'lot_expiry_mismatch':
        return 'Ce lot existe déjà avec une autre date de péremption.';
      case 'duplicate_lot':
        return 'Un même lot figure deux fois.';
      case 'invalid_expiry_date':
        return 'Date de péremption inexistante.';
      case 'lot_stock_unavailable':
        return 'Lots utilisables insuffisants : le reste est périmé, bloqué ou déjà sorti.';
      case 'lot_stock_insufficient':
        return 'Stock du lot insuffisant.';
      case 'stock_not_empty':
        return 'Le suivi par lots ne se retire que sur un stock nul.';
      case 'sale_unit_exists':
        return 'Ce conditionnement existe déjà.';
      case 'sale_unit_mismatch':
        return 'La quantité ne correspond pas à un nombre entier de conditionnements.';
      case 'measure_mismatch':
        return 'La quantité ne correspond pas aux dimensions.';
      case 'measure_not_configured':
        return 'Cet article ne se vend pas à la dimension.';
      case 'duplicate_tier':
        return 'Deux paliers ont la même quantité.';
      case 'tier_not_decreasing':
        return 'Le prix doit baisser à chaque palier.';
      case 'invalid_tier':
        return 'Palier invalide : la quantité doit être supérieure à zéro.';
      case 'default_variant_has_stock':
        return 'La variante d’origine a encore du stock : videz-la d’abord.';
      case 'variant_exists':
        return 'Une autre variante a déjà ces caractéristiques.';
      case 'duplicate_axis':
        return 'Une caractéristique ne peut figurer qu’une fois.';
      case 'too_many_variants':
        return '200 combinaisons au maximum.';
      case 'table_name_taken':
        return 'Une table porte déjà ce nom.';
      case 'table_occupied':
        return 'Une commande est déjà ouverte à cette table.';
      case 'table_inactive':
        return 'Cette table est désactivée.';
      case 'order_not_open':
        return 'Cette commande est terminée.';
      case 'order_partly_paid':
        return 'Commande déjà réglée en partie : elle ne peut plus être annulée.';
      case 'item_paid':
        return 'Ligne déjà réglée : passez par un retour de vente.';
      case 'item_not_payable':
        return 'Ligne absente, annulée ou déjà réglée. Rechargez la commande.';
      case 'exceeds_remaining':
        return 'La quantité dépasse ce qui reste à régler.';
      case 'nothing_to_send':
        return 'Rien de nouveau à envoyer en cuisine.';
      case 'nothing_to_pay':
        return 'Rien à régler sur cette commande.';
      case 'invalid_transition':
        return 'Ce bon a déjà dépassé cette étape.';
      case 'wrong_branch':
        return 'Votre caisse est ouverte dans une autre succursale.';
      case 'version_conflict':
        return "Modifié entre-temps par quelqu'un d'autre. Rechargez puis réessayez.";
    }
    if (status == 403) {
      return "Vous n'avez pas l'autorisation d'effectuer cette action.";
    }
    if (status == 401) return 'Session expirée. Reconnectez-vous.';
    if (status >= 500) return 'Erreur du serveur. Réessayez plus tard.';
    return 'La requête a été refusée.';
  }
}
