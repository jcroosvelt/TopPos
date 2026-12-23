# Sécurité

> Statut Phase 9 : revue de toutes les routes automatisée (`test/db/phase9-security.db-spec.ts`).

## En place
- Aucun secret versionné ; `.env*` ignorés (sauf `.env.example` sans valeur réelle).
- Validation stricte de l'environnement ; les erreurs de configuration ne contiennent jamais les valeurs.
- `helmet`, CORS en liste blanche (aucune origine tierce par défaut, `*` refusé en production),
  `ValidationPipe` en mode `whitelist` + `forbidNonWhitelisted`.
- Erreurs structurées : aucune trace ni message interne exposé ; `X-Request-Id` de corrélation
  (valeurs client filtrées contre l'injection d'en-têtes).
- Administration centrale : tables de la plateforme en RLS forcée (`app.platform`), comptes éditeur créés par script uniquement, jeton d'audience distincte, validation de licence serveur à chaque requête, journaux éditeur en ajout seul, MFA TOTP facultative pour l'éditeur, détection de recul d'horloge hors ligne (ADR-016).
- Base : RLS forcée, FK composites, journaux immuables, rôle applicatif non privilégié.
- Flutter : HTTPS obligatoire en release ; aucun secret embarqué.
- **Authentification (Phase 1)** : scrypt, JWT HS256 de 15 min sans permissions, jeton de
  rafraîchissement rotatif haché avec détection de rejeu, verrouillage après échecs, réponse unique
  pour compte/entreprise inconnu, mot de passe temporaire à changer, limitation de débit sur
  login/refresh/change-password.
- **Autorisation** : gardes globales fermées par défaut, permissions relues en base à chaque requête
  (suspension et révocation d'appareil immédiates), anti-escalade, dernier propriétaire protégé.
- **Identifiants par entreprise** : un même e-mail peut exister dans plusieurs entreprises, avec des mots de passe, verrouillages et sessions indépendants ; aucun administrateur ne peut voir ni agir sur le compte d'une autre entreprise (RLS + clé composite).
- **Isolation** : `tenantId` issu du jeton uniquement ; identifiants d'un autre tenant → 404 ;
  tests d'intégration sur PostgreSQL réel (`test/db/api-phase1.db-spec.ts`).
- **Audit** : connexions, échecs, créations/modifications sensibles, écrits dans la même transaction,
  sans secret.

- **Balayage automatique** : le test énumère les routes réellement montées. Sans jeton : 401 ; sans permission : 403 ; jetons
  falsifiés, expirés ou d'une autre audience : refusés ; identifiants d'une autre entreprise : aucune lecture ni écriture (empreinte
  de toutes les tables avant/après) ; entrées hostiles : jamais de 500. Une nouvelle route publique fait échouer le test tant
  qu'elle n'est pas déclarée.
- **Limitation de débit** par session (les caisses d'une même boutique partagent une adresse) ; par adresse avant connexion.
- **Corps limité à 1 Mo** ; octets nuls et caractères Unicode invalides refusés (400 `invalid_characters`).
- **Sauvegardes chiffrées** (age, clé privée hors ligne) avec contrôle d'intégrité ; restauration testée de bout en bout.
- **Web** : CSP stricte, HSTS, interdiction d'affichage dans un cadre (`mobile/web/vercel.json`).
- **Android** : sauvegarde automatique désactivée, aucune version publiée signée avec la clé de développement.

## Limites connues
- **Rate limiting** : compteurs en mémoire d'instance (voir ARCHITECTURE §3.2). À compléter par le WAF Vercel.
- **Mot de passe oublié par e-mail, MFA, SSO** : non implémentés (aucun service d'envoi configuré) ;
  réinitialisation par un administrateur.
- **Web** : le jeton de rafraîchissement est stocké dans le navigateur (chiffré mais clé accessible) ;
  un XSS pourrait l'exploiter. Compteurs de limitation de débit en mémoire d'instance.
- **Rotation du `JWT_SECRET`** : change = déconnexion de tous les utilisateurs (les jetons de
  rafraîchissement restent valides : ils sont opaques).
- **Base locale** : chiffrée AES-256-GCM sur Android/bureau, clé dans le Keystore (ADR-015) ; Web : chiffrée aussi, mais la clé reste accessible à la page (XSS).

## Dépendances
`npm audit` : **0 vulnérabilité** au 2026-12-23. Deux dépendances du CLI Prisma (`effect`, `mysql2`), jamais exécutées par l'API, sont
forcées à leur version corrigée par `overrides` dans `package.json` ; à retirer quand Prisma les aura mises à jour. La CI bloque à
partir du niveau `high`.
