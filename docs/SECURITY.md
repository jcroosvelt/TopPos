# Sécurité

> Statut Phase 1 : authentification et autorisation en place (ADR-004).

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

## Limites connues
- **Rate limiting** : compteurs en mémoire d'instance (voir ARCHITECTURE §3.2). À compléter par le WAF Vercel.
- **Mot de passe oublié par e-mail, MFA, SSO** : non implémentés (aucun service d'envoi configuré) ;
  réinitialisation par un administrateur.
- **Web** : le jeton de rafraîchissement est stocké dans le navigateur (chiffré mais clé accessible) ;
  un XSS pourrait l'exploiter. Compteurs de limitation de débit en mémoire d'instance.
- **Rotation du `JWT_SECRET`** : change = déconnexion de tous les utilisateurs (les jetons de
  rafraîchissement restent valides : ils sont opaques).
- **Base locale** : chiffrée AES-256-GCM sur Android/bureau, clé dans le Keystore (ADR-015) ; Web : chiffrée aussi, mais la clé reste accessible à la page (XSS). Sauvegardes chiffrées testées : Phase 9.

## Dépendances
`npm audit --omit=dev` signale 3 vulnérabilités « high » sur la chaîne `prisma → @prisma/config →
effect` (ReDoS dans `Schema.TemplateLiteral`, GHSA-7589-6fvf-x4pw). Analyse : ce code appartient au
**CLI Prisma** (outil de build/migration, `devDependency`) et n'est jamais exécuté dans la fonction
serverless ni sur des entrées utilisateur. Risque jugé faible ; le correctif proposé par npm
(rétrograder Prisma en 6.12) est une régression majeure injustifiée. À re-vérifier à chaque mise à
jour de Prisma. La CI bloque à partir du niveau `critical`.
