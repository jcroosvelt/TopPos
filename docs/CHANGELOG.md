# Changelog

## [1.0.0 — Phase 9, stabilisation et publication] — 2026-12-23 (validée le 2026-12-24)

Mise en ligne : Vercel construit lui-même le site (`mobile/vercel.json`, `mobile/scripts/vercel-build.sh`, Flutter épinglé).

### Ajouté (migration `20270102000000_restore_recovery`, ADR-018)
- **Écran Équipe** : employés (création, rôle, succursale, suspension, mot de passe, déconnexion), rôles et droits, succursales, appareils.
  Le serveur le permettait déjà, l'application non.
- **Sauvegarde et restauration chiffrées** (`npm run db:backup`, `db:restore`), testées de bout en bout.
- **Après une restauration**, chaque appareil renvoie seul ses ventes des 14 derniers jours, sans doublon.
- **Reprise** par un responsable des ventes laissées par un autre employé ; **réactivation** d'un appareil révoqué.
- **Test de charge** (`npm run test:load`), balayage de sécurité de toutes les routes, tests multi-appareils et 3 000 ventes hors ligne.
- **Publication** : APK et AAB signés, workflow `release.yml` sur tag, en-têtes de sécurité du site Web, guide d'utilisation.

### Corrigé
- Plusieurs caisses derrière la même connexion partageaient une seule limite de débit et se bloquaient.
- Forte charge : erreur 500 ; désormais attente, puis 503 que l'application réessaie.
- Même vente envoyée deux fois au même instant : une des deux réponses était une erreur 500.
- Lot de ventes volumineux (> 100 ko) toujours refusé ; octets nuls provoquant une erreur 500.
- Longues files d'attente : envoi environ deux fois plus rapide.
- Android : la sauvegarde automatique aurait pu restaurer une base chiffrée sans sa clé.
- Accueil : débordement sur téléphone étroit.

### Déploiement
17 migrations appliquées au projet Neon `toppos`. API et Web non déployées sur Vercel, rien sur le Play Store.

## [Phase 8 — Extensions sectorielles] — 2026-12-23 (validée)

### Ajouté (migration `20270101000000_sector_extensions`, ADR-017)
- **Boutique** : grille tailles × couleurs (3 caractéristiques, 200 combinaisons), stock par combinaison.
- **Supermarché** : rayons par succursale, scan continu, étiquettes de balance au poids.
- **Restaurant** : tables, commandes sur place et à emporter, écran de cuisine, additions entières ou partagées.
- **Pharmacie** : lots et péremptions, premier périmé sorti en premier, blocage, traçabilité jusqu'au client.
- **Quincaillerie** : conditionnements, vente à la longueur et à la surface.
- **Grossiste** : paliers de prix, tarif de gros par client, conditionnements.
- **Flutter** : écrans Restaurant, Commande, Cuisine, Lots, Rayons et balance ; réglages sur la fiche produit et la fiche client ;
  création d'une unité depuis le formulaire produit ; unité `m2` fournie aux nouvelles entreprises.

### Corrigé
- `provision:tenant`, `platform:create-admin` et `start:dev` ne démarraient pas (métadonnées Nest absentes avec `tsx`).
- Synthèse financière et rapports de retours : plan SQL pouvant dépasser 90 s sur 20 000 ventes.
- Propriétaire sans succursale attitrée : la caisse reçoit désormais les soldes et les rayons.
- Reçu à l'écran : montants à 2 décimales. Exports XLSX/PDF masqués quand le module n'est pas au contrat.

### Déploiement
Les 16 migrations sont appliquées au projet Neon `toppos`. API et Web non déployées sur Vercel.

## [Phase 7 — Administration centrale et licences] — 2026-12-22 (validée)

### Ajouté (backend, migration `20261230000000_platform_admin`, ADR-016)
- **Espace éditeur** `/admin/*` : comptes `platform_admins` (script `npm run platform:create-admin`), jeton d'audience distincte, clients, installations (préparation, activation, suspension, désactivation), licences (création, activation, renouvellement, suspension, révocation, limites, tolérance hors ligne), modules contractuels, suivi support/version, journal d'audit éditeur (ajout seul).
- **Validation de licence côté serveur** à chaque requête et à la connexion ; limites (succursales, appareils, utilisateurs) et modules (fidélité, multi-devises, bons de commande) appliqués par le serveur ; `GET /license/status`.
- **RLS « plateforme »** sur les tables d'administration (qui n'en avaient pas) ; un commerce ne lit que sa propre licence.
- Le provisionnement crée dossier client + installation (+ licence 365 j pour `provision:tenant`) ; reprise des entreprises existantes.
- Erreurs : les champs `licenseState`, `limit`, `max`, `module`, `retryAfterSeconds` sont désormais transmis dans `error`.

### Ajouté (Flutter)
- Mémorisation de la licence validée, **tolérance hors ligne** (encaissement suspendu au-delà), bandeau d'avertissement, messages d'erreur de licence.
- **Espace Super Admin** à l'adresse `/admin` (non lié depuis l'écran des commerces) : connexion, installations, licences, modules, support, clients, audit.

### Complément (migration `20261231000000_platform_admin_mfa`)
MFA TOTP de l'éditeur, détection de recul d'horloge hors ligne, réémission de clé de licence, édition des limites/tolérance dans Flutter.

### Non réalisé
Déploiement Vercel (non autorisé) ; migrations appliquées à Neon le 2026-12-23. MFA non obligatoire, pas de codes de secours.

## [Complément — reste des phases 2 à 6] — 2026-12-19

### Ajouté (backend, migrations `20261225…20261228`, ADR-010 à 015)
- **Achats** : retours fournisseur et annulation d'achat, bons de commande (brouillon → commandé → reçu/annulé).
- **Transferts** entre succursales (stock) et entre comptes financiers.
- **Balance âgée** clients/fournisseurs ; **exports** CSV/XLSX/PDF de tous les rapports.
- **Fidélité** (points, utilisation en paiement, annulation/retour), **multi-devises** sur les paiements clients (taux de change en ajout seul).
- **Flutter** : inventaire et historique des mouvements, édition produit/variantes/codes-barres, ventes en attente, scan caméra, **chiffrement de la base locale** (Android/bureau).

### Ajouté le 2026-12-22
- **Flutter** : bons de commande (créer, commander, réceptionner, annuler), transferts de stock et virements entre comptes, annulation d'un achat (appui long), points fidélité sur la fiche client, programme de fidélité et taux de change dans les Paramètres, exports XLSX/PDF des rapports (dépendance `file_saver` 0.3.1 pour l'enregistrement du fichier).
- **Multi-devises étendu** aux règlements fournisseurs, achats payés à la réception et dépenses (migration `20261229000000`).
- **Chiffrement de la base locale** aussi sur le Web (clé non protégée contre XSS).

- **Écrans complétés** : retour partiel au fournisseur (appui long sur un achat), balance âgée clients/fournisseurs (Rapports), choix de la devise du montant pour un achat payé, un règlement fournisseur et une dépense (liste des devises ayant un taux).

### Non réalisé
Paiement mobile réel (prestataire et identifiants requis ; les paiements restent `entry='manual'`), saisie en devise au **POS** (la vente est mise en file hors ligne : le taux appliqué serait celui de la synchronisation, pas celui vu par le caissier — à trancher avant), Phase 7.

## [Complément Phases 2 à 6] — 2026-12-18 — Reprise des points non aboutis

### Ajouté
- **Impression du reçu** (Phase 3/4, critère de sortie V1) : ticket PDF 80 mm généré **localement** (donc hors ligne), police Roboto
  embarquée (Apache 2.0), dépendances `pdf` et `printing` ; bouton « Imprimer le reçu ».
- **Remise en pourcentage au POS** (Phase 3), droit `sales.discount`, calcul entier identique au serveur, **hors ligne inclus**
  (opération synchronisée avec `discountPercent`).
- **Retour / remboursement dans l'interface** (Phase 3), en ligne, clé d'idempotence, motif obligatoire.
- **Retours sur ventes à crédit** (Phase 5) : migration `20261224000000_credit_sale_returns` (+ retour arrière) ; la valeur retournée
  réduit d'abord la créance, le reste est remboursé.
- **Inventaire physique et historique des mouvements** dans l'écran Stock (Phase 2) : onglet « Inventaire » (ouvrir, saisir les
  quantités comptées, clôturer avec correction des écarts, annuler) et historique par article.
- **Modification des produits et variantes** (Phase 2) : écran d'édition (nom, suivi du stock, activation), ajout de variante,
  modification (prix soumis à `products.edit_price`), ajout de code-barres ; concurrence optimiste via `version`.
- **Mise en attente / reprise d'une vente** (Phase 3) : plusieurs paniers de côté, en mémoire (perdus à la fermeture de l'application) ;
  la reprise met le panier courant non vide en attente à sa place.
- **Scanner de code-barres par caméra** (Phase 3) : ADR-010. **Défaut corrigé** : permission `INTERNET` absente du manifeste Android
  principal (release).
- **Documents manquants du §16** : `PRODUCT_OVERVIEW.md`, `AUTH_AND_PERMISSIONS.md`, `BUSINESS_RULES.md`.

### Défaut corrigé
Annulation et retour depuis un reçu ouvert via un identifiant **local** (vente venant d'être synchronisée) visaient l'identifiant
local au lieu de l'identifiant serveur (404). Test ajouté.

## [Phase 6] — 2026-12-18 — Rapports et administration

### Ajouté
- **Backend** (lecture seule, **aucune migration**) : `GET /reports/{sales,returns,stock,purchases,expenses,debts,cash-sessions,dashboard}`,
  `GET /notifications` (alertes calculées), export **CSV** (`format=csv`, neutralisation des formules). Voir ADR-009.
- **Flutter** : écran Rapports (alertes, tableau de bord du jour, barres 7 jours, rapports détaillés avec regroupements et période,
  copie CSV), Journal d'audit (lecture seule), Paramètres du commerce.
- **Tests** : 16 tests d'intégration PostgreSQL réels (`api-phase6.db-spec.ts`, dont fuseau et volumétrie 20 000 ventes), 6 tests Flutter.
- **Gestion des risques** : jours calculés dans le fuseau du commerce (au lieu d'UTC), volumétrie mesurée.

### Limites
- PDF et XLSX non faits ; alertes sans historique ; rapports en ligne seulement ; pas de balance âgée.

## [Phase 5] — 2026-12-18 — Clients, crédit, achats, dépenses, trésorerie

### Ajouté
- **Backend** : clients (limite de crédit, solde, journal), **vente à crédit** (`sales.credit`, limite verrouillée, annulation
  contre-passée), règlements de créances (espèces en caisse ou compte de trésorerie), achats (entrée de stock, dette fournisseur,
  paiements partiels, option mise à jour du prix de revient), journal et soldes fournisseurs, dépenses (catégories, annulation
  unique), comptes de trésorerie, **synthèse financière** `GET /finance/summary`. Migration `20261223000000_customers_purchases_finance`
  (+ retour arrière) : 10 tables (RLS forcée, FK composites), `sales.customer_id` / `credit_amount`, permissions
  `customers.view` et `sales.credit` (24 au total). Voir ADR-008.
- **Flutter** : écrans Clients (liste, fiche, règlement), Achats (dettes, saisie, règlement), Finances (synthèse par période,
  comptes, dépenses), option « Vente à crédit » dans le paiement du POS (client obligatoire, limite vérifiée localement puis
  revalidée par le serveur), crédit sur le reçu, nouveaux messages d'erreur.
- **Tests** : 19 tests d'intégration PostgreSQL réels (`api-phase5.db-spec.ts`) ; 10 tests Flutter.

### Défaut trouvé et corrigé pendant la phase
Le règlement d'un achat posait un `SELECT … FOR UPDATE` sur `purchases` (table en ajout seul, sans droit UPDATE) → erreur 500.
Le verrou porte désormais sur la fiche du fournisseur (test de règlements simultanés ajouté).

### Non réalisé / limites
Bons de commande, retours fournisseurs, annulation d'achat, multi-devises et taux de change, virements entre comptes, fidélité,
retours sur ventes à crédit (refusés explicitement). Règlements, achats et dépenses : en ligne seulement. La synthèse est une
estimation de gestion, pas une comptabilité réglementaire. Migrations Phase 3, 4 et 5 non appliquées à Neon.

## [Phase 4] — 2026-12-18 — Hors ligne et synchronisation

### Ajouté
- **Backend** : `POST /sync/push` (lots de 50, une transaction par opération, résultat par opération, rejeu idempotent,
  opération propre à un appareil, âge maximal 30 jours), `GET /sync/pull` (catalogue incrémental sans prix d'achat, références,
  soldes, entreprise/succursale). Migration `20261222000000_offline_sync` (+ retour arrière) : `sales.occurred_at`, `sync_operations.result`.
  Les modifications de variantes et de codes-barres font avancer `updated_at` du produit. Voir ADR-007, SYNC_PROTOCOL.md.
- **Flutter** : base locale sembast (fichier / IndexedDB), file d'envoi, vente « local d'abord » avec reçu provisoire, catalogue et caisse
  lus depuis le cache, synchronisation automatique (20 s, au démarrage, après chaque vente), indicateur d'état, écran de synchronisation
  (opérations à vérifier, réessai explicite), reprise de session hors ligne, détection d'une restauration serveur.
- **Tests** : 12 tests d'intégration backend sur PostgreSQL réel ; tests Flutter hors ligne (scénarios §5.7, voir TEST_STRATEGY.md).
- **Documentation** : ADR-007, ADR-003 finalisée, OFFLINE_FIRST.md, SYNC_PROTOCOL.md.

### Non réalisé / limites
Annulation, retours, mouvements de stock et caisse restent en ligne ; stock hors ligne indicatif ; pas de chiffrement local ; pas d'impression ;
non testé sur appareil Android réel ni sur Neon. Migrations Phase 3 et 4 non appliquées au projet Neon (déploiement à la demande du propriétaire).

## [Phase 3] — 2026-12-17 — Caisse et ventes

### Ajouté
- **Backend** : moyens de paiement, sessions de caisse (fonds, mouvements, clôture avec écart), ventes
  (remises, prix de gros, taxes, multi-paiements, monnaie), idempotence, numérotation atomique, annulation,
  retours partiels. Permission `sales.discount` (22 permissions). Migration `20261221000000_cash_and_sales`
  (+ retour arrière). Voir ADR-006.
- **Refonte visuelle (écrans de vente)** : cadre commun `AppShell` (barre latérale sur grand écran, tiroir sur téléphone), catalogue en grille avec catégories, panneau « Commande en cours », thème (champs, boutons, puces) harmonisé. Accueil (tuiles d'accès), Produits, Stock et Nouveau produit utilisent le même cadre ; la succursale unique est présélectionnée.
- **Flutter** : session de caisse (ouverture, rapport, mouvements, clôture avec écart), écran de vente (recherche / code-barres, panier, prix de gros, total estimé en arithmétique entière, paiements multiples, monnaie), clé d'idempotence stable entre essais, reçu, historique, annulation (`sales.cancel`). Messages d'erreur français pour les nouveaux codes.

### Non réalisé / reporté
Ventes à crédit et clients, mise en attente, multi-devises, paiement mobile réel, impression, rapports, hors ligne (Phase 4). Interface : remises et retours (l'API les gère ; pas d'écran), lecteur de code-barres caméra.
Migration Phase 3 non appliquée au projet Neon.

## [Phase 2] — 2026-12-17 — Catalogue et stocks

### Ajouté
- **Backend** : unités, catégories (arbre), marques, fournisseurs, produits à variantes, codes-barres,
  recherche par code (`/variants/lookup`), journal de mouvements (initial, réception, sortie, ajustement,
  perte, casse), soldes, alertes de stock bas, valorisation, rapprochement solde/journal, inventaires physiques.
  Migration `20261220000000_catalog_and_stock` (+ retour arrière). Unités de base créées au provisionnement.
- **Flutter** : liste/recherche des produits, création de produit (une variante), soldes et alertes par succursale, saisie de mouvements avec clé d'idempotence, menus selon permissions (4 tests).
- **Propriétaire** : le propriétaire provisionné n'est plus rattaché à une succursale (accès à toutes).
- **Tests** : 32 tests d'intégration PostgreSQL (isolation, permissions, concurrence, idempotence, append-only, RLS).
- **Documentation** : ADR-005, API_REFERENCE, DATABASE_SCHEMA.

### Non fait
Voir les limites de l'ADR-005. Variantes multiples, modification de produit, inventaire physique et historique des mouvements dans l'interface Flutter (disponibles via l'API).

## [Phase 1] — 2026-12-17 — Identité et multi-tenant

### Ajouté
- **Backend** : authentification (login par code entreprise, JWT + refresh rotatif, verrouillage,
  mot de passe temporaire), utilisateurs, rôles et permissions (21 permissions, 7 rôles système),
  succursales, paramètres du commerce, appareils (révocation), journal d'audit, provisionnement
  éditeur (`npm run provision:tenant`). Migration `20261218000000_auth_foundations` (+ retour arrière).
- **Flutter** : logo SVG intégré, écran de connexion, changement de mot de passe obligatoire,
  stockage sécurisé du jeton de rafraîchissement, client HTTP avec renouvellement sur 401, garde de
  navigation, accueil avec profil et permissions, déconnexion.
- **Documentation** : ADR-004, API_REFERENCE, SECURITY/DEPLOYMENT/ARCHITECTURE/DATABASE_SCHEMA mis à jour.
- **Marque** : logo vectorisé (`docs/brand/*.svg`), icônes Android/Web, identifiant d'application `app.toppos.pos`.

### Écarts et décisions
Identifiants propres à chaque entreprise (`users.tenant_id`, RLS, e-mail unique par entreprise — migration `20261219000000_tenant_scoped_users`) ; pas de fonction `SECURITY DEFINER` (politique de
lecture `tenant_slug_lookup`) ; scrypt plutôt qu'argon2id (module natif risqué en serverless) ; pas de
« mot de passe oublié » par e-mail (aucun service d'envoi configuré).

## [Phase 0] — 2026-12-17 — Fondations

### Ajouté
- **Backend** (`backend/`) : NestJS 11, configuration validée (zod), helmet, CORS, rate limiting
  indicatif, `ValidationPipe` strict, erreurs structurées, `X-Request-Id`, OpenAPI, sondes
  `GET /api/v1/health` et `/health/ready`, handler serverless Vercel.
- **Base** : schéma multi-tenant initial (19 tables), migration `20261217000000_init_multi_tenant`
  (RLS forcée, FK composites, journaux append-only, CHECK, rôle applicatif `toppos_app`),
  script de retour arrière, script de création du rôle.
- **Flutter** (`mobile/`) : Web + Android, Riverpod, go_router, thème de marque (contrastes AA
  testés), configuration par `--dart-define` (HTTPS obligatoire en release), écran d'accueil de
  vérification de l'API.
- **CI** : `backend-ci.yml`, `mobile-ci.yml`.
- **Documentation** : ARCHITECTURE, DATABASE_SCHEMA, DATABASE_MIGRATIONS, DEPLOYMENT, SECURITY,
  BRAND, ADR-001/002/003.

### Défauts trouvés et corrigés pendant la phase
- Handler serverless : le chemin d'échec utilisait `res.status()` (inexistant sur un `ServerResponse`
  brut) → API Node native.
- Version de l'API affichée `unknown` une fois compilée → import JSON typé.
- `GRANT … ON ALL TABLES` donnait des droits sur `_prisma_migrations` → révoqués.
- Contraste bleu de marque / orange insuffisant (3,9:1) → bleu nuit `#001F4D` (5,35:1).
- Riverpod 3 relance automatiquement les providers en échec : l'erreur n'était jamais affichée →
  relance automatique désactivée sur la sonde de santé.

### Vérifications exécutées (voir compte rendu de la phase)
Backend : lint, format, types, build, 30 tests unit/e2e, 29 tests PostgreSQL réels, smoke du build.
Flutter : analyse (`--fatal-infos`), 25 tests, build Web release, **APK debug Android** (SDK Android installé dans le conteneur de travail).

### Non réalisé / reporté
Déploiement réel Vercel et Neon (action externe à autoriser), exécution réelle des workflows
GitHub, authentification (Phase 1), icône d'application (logo source non exploitable).
