# ADR-004 — Authentification, sessions et appartenance aux entreprises

- **Statut :** Acceptée (Phase 1)
- **Date :** 2026-12-17

## Contexte
Plusieurs entreprises isolées utilisent la plateforme. La connexion doit identifier l'entreprise
**avant** de connaître l'utilisateur, sans contourner la RLS, sans permettre l'énumération de comptes
et en permettant une révocation immédiate (utilisateur suspendu, appareil volé).

## Décisions

1. **Identification à la connexion : code entreprise (slug) + e-mail + mot de passe.**
   Le slug est résolu par `PrismaService.resolveTenantId`, qui s'appuie sur une politique RLS
   en **lecture seule** `tenant_slug_lookup` (ligne visible seulement si `status = 'active'` et
   `slug = current_setting('app.tenant_slug')`). Une fonction `SECURITY DEFINER` a été écartée :
   `FORCE ROW LEVEL SECURITY` s'applique aussi au propriétaire de la fonction, et un accès élargi
   serait plus dangereux qu'une politique étroite et testée.
2. **Identifiants propres à chaque entreprise.** `users` porte un `tenant_id` (RLS forcée, e-mail
   unique **par entreprise**, clés composites `(tenant_id, id)` vers memberships, permissions
   individuelles et sessions). Une même personne travaillant pour deux entreprises a deux comptes
   indépendants (mots de passe, verrouillage, sessions distincts) avec le même e-mail. Le risque
   initialement identifié — un administrateur agissant sur un mot de passe partagé avec une autre
   entreprise — est supprimé **structurellement** : le compte d'une autre entreprise est invisible
   (RLS) et non référençable (clé composite). Une première version (un compte = une entreprise,
   index unique sur `memberships.user_id`) a été remplacée avant tout déploiement par la migration
   `20261219000000_tenant_scoped_users`.
3. **Mots de passe : scrypt** (module `node:crypto`, aucune dépendance native), format
   `scrypt$N$r$p$sel$hash`, N = 2^17 par défaut (`PASSWORD_SCRYPT_LOG_N`), re-hachage automatique si
   le coût configuré augmente. **Argon2id** est préférable en principe mais exige un module natif,
   risqué sur Vercel serverless ; le format versionné permet de migrer plus tard.
4. **Jeton d'accès** JWT HS256 court (15 min), revendications `sub, tid, mid, sid` seulement,
   `iss`/`aud` vérifiés, algorithme imposé (pas de `none`). **Les permissions n'y figurent pas** :
   elles sont relues en base à chaque requête (une requête de plus, mais une révocation immédiate).
5. **Jeton de rafraîchissement** opaque (`<tenantId>.<32 octets aléatoires>`), stocké haché
   (SHA-256), **rotation à chaque usage**. Un ancien jeton rejoué après 30 s (`REFRESH_REUSE_GRACE_MS`)
   révoque toute la famille de sessions (vol présumé) ; dans les 30 s il est simplement refusé
   (course réseau légitime).
6. **Anti-force brute :** verrouillage après `LOGIN_MAX_FAILURES` échecs (15 min), réponse
   identique pour entreprise inconnue / e-mail inconnu / mauvais mot de passe, calcul factice de
   hachage pour égaliser les temps, limitation de débit par route.
7. **Mots de passe temporaires** : création et réinitialisation par un administrateur produisent un
   mot de passe aléatoire affiché une seule fois, avec `must_change_password` ; tant qu'il n'est pas
   changé, toute route sauf `/auth/me`, `/auth/logout` et `/auth/change-password` répond 403.
8. **Autorisation :** gardes globales par défaut **fermées** (`@Public()` pour ouvrir),
   `@RequirePermissions(...)` (toutes requises). Règles anti-escalade : on ne peut accorder que des
   permissions que l'on possède ; on ne modifie ni ne suspend son propre compte ; le dernier
   propriétaire est protégé ; le rôle « Propriétaire » est immuable.
9. **Création d'entreprise réservée à l'éditeur** (pas d'inscription publique) :
   `npm run provision:tenant`. Une API d'administration plateforme viendra avec la Phase 7.
10. **Appareils :** l'identifiant est **attribué par le serveur** ; un identifiant fourni par le client
    n'est repris que s'il correspond à un appareil existant du même tenant. La révocation coupe
    immédiatement les sessions de l'appareil.

## Conséquences
- Une requête authentifiée coûte ≥ 1 aller-retour base (session + permissions) : acceptable, optimisable
  par cache court plus tard.
- Pas de « mot de passe oublié » par e-mail dans cette phase (aucun service d'envoi n'est configuré) :
  la réinitialisation passe par un administrateur.
- Côté Web, le jeton de rafraîchissement est conservé via `flutter_secure_storage` (chiffré mais la clé
  reste accessible au navigateur) : protection plus faible que sur Android ; jeton d'accès jamais persisté.
