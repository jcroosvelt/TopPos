# ADR-016 — Administration centrale de l'éditeur et licences (Phase 7)

**Statut** : accepté (2026-12-22). Aucune nouvelle dépendance. Migration `20261230000000_platform_admin` (+ retour arrière).

## Contexte
TopPos n'est pas un SaaS à inscription publique : l'éditeur enregistre lui-même chaque entreprise cliente, prépare son installation,
lui attribue une licence et peut la suspendre. Aucune instance ne doit fonctionner sans licence attribuée **et activée**
(MASTERPROMPT §3.3–3.4). Les tables d'administration (`client_companies`, `installations`, `installation_licenses`, `license_events`,
`installation_modules`) existaient depuis la Phase 0 **sans RLS**, accessibles en lecture/écriture au rôle applicatif.

## Décisions
1. **Contexte plateforme en base** : fonction `app_is_platform()` (GUC `app.platform = 'on'`, posé par transaction via
   `PrismaService.withPlatform`). Les tables de la plateforme passent en **RLS FORCE** : sans ce contexte, aucune ligne n'est visible ni
   modifiable. Un commerce garde une lecture **seule** de SA propre installation, SA licence et SES modules (politiques `tenant_read_own`).
2. **Comptes éditeur séparés** (`platform_admins`), jamais des utilisateurs d'entreprise ; le rôle « Super administrateur » n'est pas
   attribuable dans une entreprise. **Création uniquement par script** (`npm run platform:create-admin`, mot de passe temporaire affiché
   une fois, changement obligatoire) : aucune route d'inscription ni de création de compte éditeur n'existe en HTTP.
3. **Authentification éditeur** : JWT HS256 d'**audience distincte** (`toppos-platform`), durée courte (`PLATFORM_TOKEN_TTL_SECONDS`,
   30 min par défaut), **sans jeton de rafraîchissement** (reconnexion). Compte relu en base à chaque requête (suspension immédiate),
   verrouillage après échecs répétés, limitation de débit, réponse identique pour un compte inconnu. Un jeton de commerce ne passe pas sur
   `/admin/*` et inversement. Le jeton n'est gardé qu'en mémoire côté Flutter.
4. **Validation de licence côté serveur à chaque requête** (`JwtAuthGuard` → `LicenseService.assertActive`) et à la connexion/au
   rafraîchissement (après vérification des identifiants, pour ne rien révéler à un tiers) : installation `active` + licence `active` +
   période valide, sinon **403 `license_inactive`** avec `licenseState`. Seuls `auth/me`, `auth/logout` et `license/status` restent
   accessibles (`@AllowInactiveLicense`) pour que l'application puisse expliquer la situation. Aucun statut venant de Flutter n'est cru.
5. **Cycle de vie** : installation `planned → active ⇄ suspended → decommissioned` ; licence `draft → active ⇄ suspended`, `→ revoked`
   (définitif). L'échéance est évaluée à la volée (pas de tâche planifiée) ; le **renouvellement** repousse `expires_at`. Une seule
   licence active par installation (index partiel existant → 409). La **clé de licence** (`TP-…`) n'est renvoyée qu'à la création, seul son
   SHA-256 est stocké ; elle sert de référence d'attribution communiquée au client (elle n'est pas un secret d'authentification des
   requêtes : l'identité vient de l'entreprise et du compte).
6. **Limites et modules contractuels** appliqués par le serveur : `max_branches`, `max_devices`, `max_users` à la création
   (403 `license_limit_reached`) ; modules optionnels `loyalty`, `multi_currency`, `purchase_orders`, `exports` (403 `module_disabled`).
   Le programme de fidélité inactif par contrat est traité comme absent dans la vente. Les modules de base sont toujours inclus.
7. **Tolérance hors ligne** : le serveur renvoie `license{state, valid, expiresAt, offlineGraceHours, validatedAt, limits, modules}`
   avec le profil. Flutter mémorise la dernière réponse et suspend **l'encaissement** (jamais la file de ventes ni la consultation) quand
   `validatedAt + offlineGraceHours` (plafonné à `expiresAt + grace`) est dépassé, ou dès que le serveur déclare la licence non valide.
   Avertissement 14 jours avant l'échéance et pendant la tolérance. `validatedAt` est l'horodatage **serveur** (l'horloge de l'appareil
   n'allonge pas la tolérance, mais une horloge reculée peut la prolonger localement : limite connue, le serveur refuse de toute façon
   dès la reconnexion).
8. **Audit** : `license_events` (ajout seul, existant) pour chaque action de licence ; `platform_audit_logs` (ajout seul) pour toute
   intervention de l'éditeur (connexions, clients, installations, licences, modules, support), écrit dans la même transaction.
   `support_records` (ajout seul) : notes, incidents, mises à jour, sauvegardes par installation. Aucun secret dans ces journaux.
9. **Provisionnement** : `ProvisioningService` crée désormais aussi le dossier client + l'installation. `npm run provision:tenant`
   active immédiatement (licence 365 j par défaut, `--license-days`, tous les modules) ; `POST /admin/installations` prépare une
   installation **planifiée**, sans licence : inutilisable tant que l'éditeur n'a pas activé l'installation et une licence.
   Migration de reprise : toute entreprise existante reçoit dossier + installation active + licence active sans échéance (clé inconnue).
10. **Dernière validation** : `last_license_check_at` mis à jour au plus toutes les 5 minutes lors d'une requête valide (information de
    suivi, jamais bloquante).

## Compléments (2026-12-22, migration `20261231000000_platform_admin_mfa`)
- **Double authentification TOTP** (RFC 6238, SHA-1, 6 chiffres, pas de 30 s, fenêtre ±1) pour l'éditeur, sans dépendance : secret chiffré
  AES-256-GCM avec une clé dérivée de `JWT_SECRET` (**changer `JWT_SECRET` exige de réactiver la MFA**), anti-rejeu (`totp_last_step`),
  activation confirmée par un code, désactivation par mot de passe + code. Un mauvais code compte comme un échec (verrouillage). Elle reste
  **facultative par compte** (recommandée) : l'éditeur l'active depuis l'espace `/admin`.
- **Recul d'horloge** : Flutter mémorise l'horloge locale à la réception de la licence ; une horloge ramenée avant cette date (marge 5 min)
  bloque l'encaissement jusqu'à une nouvelle validation serveur.
- **Réémission de clé** (`POST /admin/licenses/:id/rotate-key`) : pour les licences de reprise (clé inconnue), perte ou fuite.
- Édition des limites/tolérance et réémission de clé dans l'espace Flutter.

## Limites connues
- Pas de rotation automatique du mot de passe éditeur ; MFA non obligatoire ; pas de codes de secours (réinitialisation : script/SQL par le propriétaire).
- Le jeton éditeur Web est en mémoire de page : un XSS pendant la session l'exposerait (durée 30 min, MFA possible).
- Une seule licence « de référence » par installation ; pas de facturation ni de paiement automatique (interdit par la spécification).
- Les migrations 20261224 à 20261230 ne sont **pas** appliquées à Neon (aucun déploiement autorisé).
