# Architecture TopPos

> Statut : **Phase 0** (fondations). Mis à jour le 2026-12-17.
> Référence produit : [`MASTERPROMPT_TOPPOS.md`](../MASTERPROMPT_TOPPOS.md).

## 1. Vue d'ensemble

```text
┌──────────────────────────── mobile/ (Flutter) ────────────────────────────┐
│  Web (Vercel)  +  Android (APK/AAB)  — une seule base de code Dart        │
│  Riverpod · go_router · repositories · domaine partagé                    │
└───────────────────────────────┬───────────────────────────────────────────┘
                                │ HTTPS / REST  (/api/v1)
┌───────────────────────────────▼───────────────────────────────────────────┐
│  backend/ — NestJS 11 en fonction serverless Vercel (stateless)           │
│  validation · erreurs structurées · helmet · CORS · rate limit · OpenAPI  │
└───────────────────────────────┬───────────────────────────────────────────┘
                                │ Prisma 7 + adapter pg, pool court
┌───────────────────────────────▼───────────────────────────────────────────┐
│  Neon PostgreSQL — RLS par tenant, FK composites, journaux append-only    │
└───────────────────────────────────────────────────────────────────────────┘
```

Chaque entreprise cliente dispose d'une **installation privée** créée par l'éditeur
(master prompt §3) : il n'existe aucune inscription publique. Le code est commun ;
l'identité, les licences et l'isolation sont portées par la base de données.

## 2. Organisation du dépôt

| Dossier | Contenu |
| --- | --- |
| `backend/` | API NestJS, schéma Prisma, migrations SQL, tests |
| `mobile/` | Application Flutter (Web + Android) |
| `docs/` | Documentation technique et ADR |
| `.github/workflows/` | CI (backend, mobile) |

Le master prompt suggère trois dépôts. Un **monorepo** est retenu pour l'instant : voir
[ADR-001](DECISIONS/ADR-001-architecture.md).

## 3. Backend

### 3.1 Compatibilité NestJS ⇄ Vercel serverless (vérifiée)

La première mission exigeait de vérifier cette compatibilité. Résultats **obtenus localement** :

- l'application Nest est initialisée **une fois par instance** (`src/serverless.ts`) et réutilisée
  tant que l'instance reste chaude ; aucun état métier n'est conservé en mémoire ;
- l'initialisation en échec **n'est pas mise en cache** (la requête suivante réessaie) et ne
  divulgue aucun détail au client (test `serverless.e2e-spec.ts`) ;
- le point d'entrée `api/index.js` charge le build `tsc` (`dist/`) : Vercel exécute exactement le
  code testé, sans recompilation des décorateurs ;
- aucune connexion base de données n'est ouverte au démarrage (connexion paresseuse) ;
- `npm run smoke:dist` démarre le handler compilé et interroge `/api/v1/health`.

**Non vérifié :** un déploiement réel sur Vercel. Il dépend de la création du projet Vercel et de la
base Neon par le propriétaire du compte (voir [DEPLOYMENT.md](DEPLOYMENT.md)).

### 3.2 Contraintes serverless respectées

- Stateless, aucun worker, aucun WebSocket, aucune file de tâches.
- Pool `pg` limité (`DB_POOL_MAX`, défaut 3) et URL **poolée** Neon à l'exécution ;
  URL **directe** réservée aux migrations.
- **Limite connue :** le `ThrottlerGuard` stocke ses compteurs en mémoire d'instance. Sur
  Vercel, chaque instance a son propre compteur : la limitation est donc *indicative*.
  La protection réelle contre le trafic abusif doit venir du pare-feu Vercel (WAF / rate
  limiting de plateforme) ; un compteur partagé sera étudié lorsque des endpoints
  d'authentification existeront (Phase 1).

### 3.3 Modules actuels

| Module | Rôle |
| --- | --- |
| `config/env.ts` | Validation stricte des variables d'environnement (zod), sans fuite de valeurs |
| `common/` | Identifiant de corrélation `X-Request-Id`, format d'erreur unique |
| `prisma/` | Accès base, helper `withTenant` (contexte RLS par transaction) |
| `health/` | `GET /api/v1/health` (vivacité) et `/health/ready` (base de données) |
| `auth/` | Connexion, refresh rotatif, mot de passe, gardes JWT et permissions globales |
| `access/` | Catalogue de permissions, rôles système, règle anti-escalade |
| `users/`, `roles/`, `branches/`, `business/`, `devices/` | Gestion de l'entreprise (permissions dédiées) |
| `audit/` | Journal d'audit (lecture) et service d'écriture transactionnelle |
| `provisioning/` | Création d'une entreprise (script éditeur `provision:tenant`, API `/admin/installations`) |
| `licensing/` | Validation de licence côté serveur, limites et modules contractuels, `GET /license/status` |
| `platform/` | Administration centrale de l'éditeur : authentification, clients, installations, licences, support, audit (`/admin/*`) |
| `catalog/`, `stock/` | Catalogue à variantes, journal de stock append-only (ADR-005) |
| `sales/` | Sessions de caisse, ventes, paiements, annulations, retours (ADR-006) |
| `sectors/` | Extensions activables : boutique, supermarché, restaurant, pharmacie, quincaillerie, grossiste ; moteur de prix commun (ADR-017) |
| `cli/` | Commandes éditeur compilées (`provision:tenant`, `platform:create-admin`) |
| `bootstrap.ts` | Configuration commune serveur local / serverless |

### 3.4 Convention d'isolation multi-tenant

Deux couches **complémentaires** (master prompt §4.3) :

1. filtrage explicite `tenantId` dans chaque requête métier côté serveur ;
2. Row-Level Security PostgreSQL, activée par `PrismaService.withTenant(tenantId, fn)`.

Le `tenantId` ne provient **jamais** d'un champ envoyé par le client : il est dérivé de
l'identité authentifiée (jeton d'accès → session → appartenance) depuis la Phase 1. `withTenant` refuse tout identifiant qui n'est pas un UUID.

## 4. Application Flutter

- Architecture **par fonctionnalités** (`lib/features/<feature>/{domain,data,presentation}`),
  configuration et thème transverses dans `lib/core` et `lib/app`.
- État : Riverpod 3 (relance automatique des providers désactivée là où une relance explicite
  est voulue). Navigation : go_router (URLs sans `#` sur le Web).
- Configuration de build par `--dart-define=API_BASE_URL=…` ; **HTTPS obligatoire en release**.
- Aucun secret dans l'application (tout ce qui est compilé est lisible).
- Thème centralisé (`BrandColors`, `AppTheme`) ; contrastes AA vérifiés par test.

Le stockage local (SQLite/Drift sur Android, IndexedDB sur Web), la file de synchronisation et
l'impression arriveront en Phases 3-4, derrière des abstractions de dépôt.

## 5. Fonctionnement hors connexion (Phase 0)

Aucune fonctionnalité métier n'existe encore ; l'écran d'accueil ne présente donc **que** le
statut de l'API et n'affiche volontairement aucun état de synchronisation (le statut réseau ne
doit jamais être confondu avec le statut de synchronisation — master prompt §5.6). Le contrat
de synchronisation est amorcé côté base (`sync_operations`, clé d'idempotence unique par tenant).

## 6. Hypothèses et écarts documentés

Voir [DECISIONS/ADR-001-architecture.md](DECISIONS/ADR-001-architecture.md) (section « Écarts et
incohérences du master prompt »).
