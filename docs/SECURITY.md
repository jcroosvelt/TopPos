# Sécurité

> Statut Phase 0. Les contrôles d'authentification et d'autorisation arrivent en Phase 1.

## En place
- Aucun secret versionné ; `.env*` ignorés (sauf `.env.example` sans valeur réelle).
- Validation stricte de l'environnement ; les erreurs de configuration ne contiennent jamais les valeurs.
- `helmet`, CORS en liste blanche (aucune origine tierce par défaut, `*` refusé en production),
  `ValidationPipe` en mode `whitelist` + `forbidNonWhitelisted`.
- Erreurs structurées : aucune trace ni message interne exposé ; `X-Request-Id` de corrélation
  (valeurs client filtrées contre l'injection d'en-têtes).
- Base : RLS forcée, FK composites, journaux immuables, rôle applicatif non privilégié.
- Flutter : HTTPS obligatoire en release ; aucun secret embarqué.

## Limites connues
- **Rate limiting** : compteurs en mémoire d'instance (voir ARCHITECTURE §3.2). À compléter par le WAF Vercel.
- **Authentification, JWT, refresh tokens, permissions** : non implémentés (Phase 1).
- **Chiffrement des données locales, sauvegardes chiffrées testées** : Phases 4 et 9.

## Dépendances
`npm audit --omit=dev` signale 3 vulnérabilités « high » sur la chaîne `prisma → @prisma/config →
effect` (ReDoS dans `Schema.TemplateLiteral`, GHSA-7589-6fvf-x4pw). Analyse : ce code appartient au
**CLI Prisma** (outil de build/migration, `devDependency`) et n'est jamais exécuté dans la fonction
serverless ni sur des entrées utilisateur. Risque jugé faible ; le correctif proposé par npm
(rétrograder Prisma en 6.12) est une régression majeure injustifiée. À re-vérifier à chaque mise à
jour de Prisma. La CI bloque à partir du niveau `critical`.
