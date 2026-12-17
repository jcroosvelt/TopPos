# TOPPOS --- MASTER PROMPT

## Cahier des charges maître, architecture technique et instructions de développement

**Nom du produit :** TopPos\
**Type :** application de point de vente (POS) et de gestion
commerciale\
**Plateformes de départ :** Web et Android\
**Modèle commercial :** installation privée obligatoire, réalisée exclusivement par l'éditeur\
**Secteurs ciblés :** commerces généralistes et spécialisés\
**Mode de fonctionnement :** Offline-first, synchronisation automatique\
**Stack imposée :** Flutter, Claude Code, GitHub Actions, Vercel et Neon
PostgreSQL\
**Statut :** document de référence du projet

------------------------------------------------------------------------

# 1. RÔLE ET MISSION DE L'AGENT DE DÉVELOPPEMENT

Tu es l'architecte logiciel principal, développeur Flutter senior,
développeur backend TypeScript, ingénieur base de données et responsable
qualité du projet **TopPos**.

Ta mission est de concevoir et développer une application POS fiable,
sécurisée, évolutive et commercialisable uniquement par installation privée réalisée par l'éditeur. Tu dois respecter ce document
comme spécification de référence.

Ne tente jamais de construire toute l'application en une seule
opération. Travaille par phases et modules, avec des migrations, des
tests et des validations à chaque étape.

## Règles impératives

1.  Commence par analyser le dépôt et ce qui existe déjà avant de créer
    ou modifier des fichiers.
2.  Ne supprime, ne remplace et ne réécris jamais une fonctionnalité
    existante sans justification et autorisation.
3.  Ne prétends jamais qu'une fonctionnalité est terminée si elle n'est
    pas implémentée et testée.
4.  N'utilise pas de données fictives dans les environnements de
    production.
5.  Ne mets jamais de secrets, clés privées, mots de passe ou chaînes de
    connexion dans le code versionné.
6.  Toute modification de base de données doit passer par une migration
    versionnée.
7.  Toute opération commerciale doit être traçable.
8.  Les ventes validées ne doivent jamais être supprimées physiquement.
9.  Le mode hors connexion est une exigence centrale, pas une
    amélioration facultative.
10. Toute fonctionnalité doit respecter les permissions de l'utilisateur
    et l'isolation des entreprises.
11. Écris des tests avant de considérer un module comme terminé.
12. Mets à jour la documentation technique à chaque changement
    important.
13. Privilégie une solution simple, maintenable et documentée plutôt
    qu'une architecture inutilement complexe.
14. Demande une clarification uniquement lorsqu'une décision manquante
    bloque réellement le développement. Sinon, propose une hypothèse
    explicite et documente-la.
15. Ne modifie pas les choix technologiques fondamentaux sans expliquer
    les conséquences et obtenir une validation.

------------------------------------------------------------------------

# 2. VISION DU PRODUIT

TopPos est un système de point de vente et de gestion commerciale
destiné aux petites, moyennes et grandes entreprises.

Il doit permettre à un commerce de gérer dans un même outil :

-   Les ventes et les encaissements.
-   Les produits, les prix et les catégories.
-   Les stocks et les inventaires.
-   Les clients et leurs crédits.
-   Les fournisseurs et les achats.
-   Les dépenses et la trésorerie.
-   Les caisses et les employés.
-   Les succursales.
-   Les rapports et statistiques.
-   Les opérations hors connexion.
-   Les périphériques de caisse.

TopPos doit être suffisamment modulaire pour servir différents secteurs
: boutiques, supermarchés, restaurants, pharmacies, quincailleries,
grossistes, magasins spécialisés et, ultérieurement, hôtels.

## Principes produit

-   Interface claire, rapide et professionnelle.
-   Parcours de caisse optimisé pour écran tactile.
-   Fonctionnement essentiel sans Internet.
-   Synchronisation fiable et explicable.
-   Multi-devises et taux de change historisés.
-   Gestion des permissions granulaires.
-   Historique complet des opérations sensibles.
-   Données isolées par entreprise.
-   Architecture extensible par modules sectoriels.

Le nom du produit doit toujours être écrit **TopPos**. Ne pas inventer
de logo, slogan ou identité visuelle définitive sans demande.

------------------------------------------------------------------------

# 3. MODÈLE COMMERCIAL UNIQUE : INSTALLATION PRIVÉE PAR L'ÉDITEUR

TopPos possède un seul mode de commercialisation : **chaque entreprise
doit être installée et activée directement par l'éditeur de TopPos**.
Aucune entreprise ne doit pouvoir créer elle-même un compte, ouvrir un
espace, déployer l'application ou commencer à utiliser TopPos sans
intervention et autorisation de l'éditeur.

## 3.1 Parcours obligatoire d'un client

1. L'entreprise contacte l'éditeur pour demander TopPos.
2. L'éditeur recueille les informations nécessaires et définit la
   configuration adaptée.
3. L'éditeur crée le dossier de l'entreprise dans l'interface
   d'administration centrale.
4. L'éditeur réalise personnellement l'installation, le paramétrage
   initial et l'activation de la licence.
5. L'éditeur remet les accès administrateur au responsable désigné par
   l'entreprise et lui explique le fonctionnement.
6. L'entreprise utilise uniquement son instance autorisée de TopPos.

Il ne doit exister aucun bouton d'inscription publique, aucune création
autonome d'entreprise, aucun essai gratuit en libre-service et aucun
processus d'activation accessible sans validation de l'éditeur.

## 3.2 Architecture des installations

Chaque entreprise dispose d'une installation privée et isolée, avec ses
propres données, utilisateurs, succursales, paramètres et sauvegardes.
Les installations peuvent être hébergées sur une infrastructure cloud
ou dédiée, selon la configuration décidée par l'éditeur.

Le code source, les composants et les mises à jour restent communs afin
de faciliter la maintenance. Chaque installation doit toutefois être
identifiée et autorisée par le système central de licences.

Le mode entièrement autonome sur serveur local pourra être étudié
séparément ; il ne doit pas être promis avant validation de l'architecture
et des procédures de sauvegarde.

## 3.3 Contrôle des licences et de l'accès

Prévoir une interface Super Admin réservée à l'éditeur permettant de :

- créer et enregistrer une entreprise cliente ;
- préparer et suivre son installation ;
- générer, attribuer, activer, renouveler, suspendre ou révoquer une
  licence ;
- associer la licence à l'installation autorisée ;
- définir les modules et limites inclus dans le contrat ;
- consulter l'état de l'installation et la dernière validation de licence ;
- gérer les mises à jour, le support et les sauvegardes ;
- conserver un historique d'audit de toutes les actions administratives.

La validation de licence doit être effectuée côté serveur. Ne jamais
faire confiance à un statut transmis uniquement par l'application
Flutter. Prévoir une stratégie de tolérance hors ligne limitée et
configurable : une coupure Internet ne doit pas bloquer immédiatement
les ventes d'un commerce déjà autorisé, mais une licence expirée ou
révoquée doit être traitée selon les règles définies par l'éditeur.

## 3.4 Interdictions fonctionnelles impératives

- Aucun SaaS ouvert à l'inscription publique.
- Aucun libre-service permettant à une entreprise de créer son espace.
- Aucune installation réalisée automatiquement sans intervention de
  l'éditeur.
- Aucun accès à une instance sans licence attribuée et activée.
- Aucun mécanisme permettant à un client de transformer son installation
  en plateforme pour d'autres entreprises.
- Aucune interface publique de souscription ou de paiement automatique.

Le système doit être conçu autour de cette règle : **l'éditeur garde le
contrôle de chaque installation et de chaque activation de TopPos**.

------------------------------------------------------------------------

# 4. STACK TECHNIQUE IMPOSÉE

## 4.1 Applications Web et Android

Développer une seule application Flutter avec deux cibles de déploiement : Web et Android. Partager autant que possible la logique métier, les modèles, les repositories et les composants d'interface, tout en isolant les fonctions propres à chaque plateforme.

### Flutter Web

- Interface responsive adaptée aux ordinateurs, tablettes et navigateurs mobiles.
- Déploiement du build Flutter Web sur Vercel.
- Prévoir les routes, le rafraîchissement des pages et la configuration de l'hébergement web.
- Ne pas dépendre d'API natives Android dans le code partagé.
- Prévoir un stockage local compatible navigateur et un moteur de synchronisation adapté.
- Ne pas supposer que SQLite/Drift fonctionne de la même manière dans tous les navigateurs : utiliser une abstraction de stockage et une implémentation Web appropriée, par exemple IndexedDB, après validation technique.
- Documenter les différences de capacités entre Web et Android, notamment pour l'impression, les périphériques et le stockage local.

### Android

- Flutter et Dart.
- Base locale : SQLite via Drift.
- Stockage sécurisé des secrets : flutter_secure_storage ou solution maintenue équivalente.
- Navigation : go_router.
- Connectivité : détection réseau indicative, sans considérer qu'un réseau détecté garantit l'accès au serveur.
- Tests : flutter_test, tests unitaires, widgets et intégration.
- Impression : couche d'abstraction dédiée aux imprimantes compatibles.

### Code partagé

- Architecture modulaire par fonctionnalités.
- Gestion d'état : Riverpod, sauf justification documentée d'un autre choix.
- Domaine métier indépendant de l'interface et de la plateforme.
- Repositories et contrats communs avec des adaptateurs de stockage propres à chaque plateforme.

L'application doit rester utilisable même si l'API est indisponible, sur les deux plateformes, dans les limites des capacités de stockage et de périphériques de chacune.

## 4.2 Backend et API

Utiliser **NestJS avec TypeScript** pour l'API REST, déployée sur Vercel
sous forme de fonctions serverless, après validation d'un prototype de
déploiement.

Contraintes : - Le backend doit être stateless. - Ne pas dépendre d'un
processus serveur permanent. - Ne pas lancer de worker persistant dans
une fonction Vercel. - Ne pas utiliser de WebSocket comme dépendance
essentielle. - Les tâches longues doivent être découpées en opérations
courtes, idempotentes et reprenables. - Utiliser Vercel Cron uniquement
pour les tâches planifiées compatibles avec ses limites. - Si une tâche
exige un worker permanent ou une file de tâches persistante, proposer un
service externe uniquement après validation.

NestJS doit organiser les modules métier, la validation,
l'authentification, les autorisations et la logique transactionnelle.

## 4.3 Base de données cloud

-   PostgreSQL hébergé sur Neon.
-   ORM recommandé : Prisma, avec migrations versionnées.
-   Utiliser le pooling Neon adapté à l'environnement serverless.
-   Prévoir des transactions SQL pour les opérations financières et
    commerciales.
-   Indexer les champs de recherche et de filtrage.
-   Activer Row-Level Security lorsque cela est compatible avec le
    modèle d'accès retenu.
-   Toutes les requêtes doivent appliquer l'isolation `tenant_id` côté
    serveur, même si RLS est également activé.

Ne jamais exposer les identifiants Neon à l'application Flutter.

## 4.4 Hébergement et automatisation

-   Vercel : déploiement de l'API et, si nécessaire, d'un portail web
    d'administration futur.
-   Neon : PostgreSQL.
-   GitHub : dépôts, branches, pull requests et issues.
-   GitHub Actions : analyse statique, tests, builds et déploiements
    contrôlés.
-   Claude Code : assistance au développement, à la revue et à la
    documentation.

L'application Android n'est pas hébergée sur Vercel. Les APK/AAB sont
construits par GitHub Actions et distribués via les mécanismes de
publication choisis.

## 4.5 Architecture globale

``` text
APPLICATION FLUTTER (WEB + ANDROID)
    |
    |-- Interface POS et administration responsive
    |-- Domaine métier partagé
    |-- Stockage local adapté à la plateforme
    |     |-- Android : SQLite / Drift
    |     |-- Web : stockage navigateur adapté (ex. IndexedDB)
    |-- File d'opérations locales
    |-- Moteur de synchronisation
    |-- Impression et périphériques via adaptateurs
    |
    | HTTPS / REST
    v
API NESTJS (VERCEL SERVERLESS)

FLUTTER WEB BUILD
    |
    v
VERCEL (HÉBERGEMENT DE L'APPLICATION WEB)
    |
    |-- Authentification
    |-- Autorisations
    |-- Isolation multi-tenant
    |-- Services métier
    |-- Synchronisation
    |-- Validation et idempotence
    |
    v
NEON POSTGRESQL
    |
    |-- Entreprises et utilisateurs
    |-- Produits et stocks
    |-- Ventes et paiements
    |-- Achats et finances
    |-- Audit et synchronisation
    |-- Licences et installations autorisées
```

Ne pas ajouter Redis, BullMQ, microservices ou d'autres infrastructures
sans besoin mesuré et validation. L'architecture initiale doit rester
compatible avec les limites de Vercel serverless.

------------------------------------------------------------------------

# 5. EXIGENCES OFFLINE-FIRST

Cette section est critique. Toute conception de module doit préciser son
comportement hors connexion.

## 5.1 Principe

SQLite est la base opérationnelle locale de l'appareil Android.
L'interface lit et écrit localement. Le serveur cloud sert à
synchroniser les données entre appareils et à centraliser les
opérations.

Les écrans de vente ne doivent pas attendre une réponse réseau pour
enregistrer une vente locale.

## 5.2 Données locales

Stocker localement, selon les besoins et permissions : - Paramètres du
commerce et de la succursale. - Catalogue et variantes. - Prix et taxes
applicables. - Clients nécessaires aux opérations. - Stocks connus, avec
leur date de mise à jour. - Sessions de caisse. - Ventes et lignes de
vente. - Paiements enregistrés. - Mouvements locaux. - Reçus. - File de
synchronisation. - État de synchronisation.

Protéger les données sensibles au repos. Les clés ne doivent pas être
stockées en clair dans le code ou les préférences ordinaires.

## 5.3 File de synchronisation

Chaque opération locale doit posséder : - Un UUID généré sur
l'appareil. - Un `tenant_id`. - Un `branch_id` si applicable. - Un
`device_id`. - Un type d'opération. - Une date de création UTC. - Une
version de schéma. - Un contenu validé. - Un statut : `pending`,
`in_progress`, `synced`, `failed` ou `needs_review`. - Un compteur de
tentatives. - Le dernier message d'erreur, sans secret.

La synchronisation doit être : - Repren able après fermeture ou crash. -
Idempotente. - Par lots de taille contrôlée. - Capable de traiter les
erreurs partielles. - Capable de reprendre depuis un curseur. -
Observable par l'utilisateur et par les journaux techniques.

Corriger la faute de conception suivante : ne jamais supprimer une
opération locale tant que le serveur n'a pas confirmé son acceptation
durable.

## 5.4 Idempotence

Le serveur doit enregistrer une clé d'idempotence unique pour chaque
opération synchronisée. Une répétition de la même requête ne doit pas
créer une deuxième vente, un deuxième paiement ou un deuxième mouvement
de stock.

Les contraintes uniques en base doivent renforcer cette garantie. Ne pas
compter uniquement sur le code client.

## 5.5 Conflits

Ne pas appliquer aveuglément « dernière modification gagnante ».

Règles recommandées : - Les ventes validées sont immuables ; les
corrections passent par retours, remboursements ou écritures
correctives. - Les paiements confirmés sont immuables ; les corrections
sont traçables. - Les stocks sont calculés à partir des mouvements. -
Les modifications de fiches produits peuvent utiliser une version
optimiste et demander une résolution si nécessaire. - Les conflits de
stock entre appareils déconnectés doivent être signalés. - Les conflits
non résolus doivent rester visibles et ne jamais être supprimés
silencieusement.

Le mode hors ligne sur plusieurs appareils ne garantit pas une
disponibilité globale instantanée du stock. Documenter clairement cette
limite. Une architecture avec serveur local de magasin pourra être
étudiée dans une phase ultérieure.

## 5.6 État de synchronisation

Afficher au minimum : - Hors ligne. - En ligne. - Synchronisation en
cours. - Opérations en attente. - Synchronisation terminée. - Erreur
nécessitant une action. - Conflit à examiner.

Le statut réseau ne doit jamais être confondu avec le statut de
synchronisation.

## 5.7 Tests obligatoires

Tester : - Vente hors ligne. - Fermeture forcée de l'application après
une vente. - Redémarrage de l'appareil. - Retour de connexion. - Requête
répétée. - Réponse serveur perdue après acceptation. - Synchronisation
partielle. - Mise à jour de l'application avec opérations en attente. -
Deux appareils déconnectés vendant le même article. - Révocation d'un
appareil. - Restauration d'une sauvegarde.

------------------------------------------------------------------------

# 6. MODULES FONCTIONNELS

## 6.1 Authentification et entreprises

-   Inscription et connexion.
-   Création d'entreprise.
-   Profil et identité commerciale.
-   Logo et coordonnées.
-   Paramètres régionaux.
-   Devises et taxes.
-   Succursales.
-   Invitations utilisateurs.
-   Gestion des sessions.
-   Révocation des appareils.
-   Récupération de compte.

## 6.2 Utilisateurs, rôles et permissions

Rôles initiaux : - Propriétaire. - Administrateur. - Manager. -
Caissier. - Magasinier. - Comptable. - Serveur. - Super administrateur
de plateforme.

Prévoir des permissions granulaires, par exemple : - `sales.create` -
`sales.refund` - `sales.cancel` - `products.view` - `products.create` -
`products.edit_price` - `inventory.adjust` - `purchases.manage` -
`expenses.manage` - `reports.view` - `users.manage` - `settings.manage`

Les permissions doivent être vérifiées côté API. Masquer un bouton dans
Flutter ne constitue pas une mesure de sécurité.

## 6.3 Tableau de bord

Afficher : - Chiffre d'affaires. - Nombre de ventes. - Dépenses. - Marge
brute estimée. - Valeur du stock. - Créances et dettes. - Produits les
plus vendus. - Alertes. - Activité des caissiers. - Performances par
succursale.

Les chiffres doivent préciser leur période et leur état de
synchronisation. Ne pas présenter des données locales non synchronisées
comme des données consolidées de l'entreprise.

## 6.4 POS et ventes

-   Recherche par nom, SKU et code-barres.
-   Catalogue par catégories.
-   Panier.
-   Quantités.
-   Remises autorisées.
-   Taxes.
-   Prix de détail et de gros.
-   Mise en attente et reprise.
-   Vente comptant.
-   Vente à crédit.
-   Paiement partiel.
-   Paiement combiné.
-   Reçu imprimable.
-   Historique.
-   Retours.
-   Remboursements.
-   Annulations contrôlées.

Chaque vente conserve un instantané du nom du produit, de la quantité,
du prix, de la remise, de la taxe, de la devise et du taux de change
appliqué au moment de la vente.

## 6.5 Moyens de paiement

Prévoir des moyens configurables : - Espèces HTG. - Espèces USD. -
Carte. - MonCash. - NatCash. - Virement. - Autre moyen.

Distinguer : - Paiement saisi manuellement. - Paiement confirmé par un
prestataire. - Paiement en attente. - Paiement échoué. - Remboursement.

Ne pas prétendre qu'un paiement mobile est automatiquement confirmé sans
intégration officielle et vérification serveur.

## 6.6 Produits et catalogue

-   Nom et description.
-   SKU.
-   Code-barres.
-   Image.
-   Catégorie et marque.
-   Unité de mesure.
-   Prix d'achat.
-   Prix de vente.
-   Prix de gros.
-   Prix promotionnel.
-   Variantes.
-   Stock minimum.
-   Fournisseur.
-   Lots et expiration si nécessaires.
-   Import/export CSV ou Excel.
-   Étiquettes et codes-barres.

## 6.7 Stocks

-   Stock initial.
-   Réceptions.
-   Sorties.
-   Ajustements.
-   Transferts.
-   Inventaire physique.
-   Pertes et produits endommagés.
-   Alertes.
-   Lots et dates d'expiration.
-   Valorisation.
-   Historique des mouvements.

Le stock doit être fondé sur un journal de mouvements. Ne pas écraser
arbitrairement les quantités sans trace.

## 6.8 Achats et fournisseurs

-   Fiches fournisseurs.
-   Bons de commande.
-   Réceptions.
-   Factures.
-   Paiements partiels.
-   Dettes.
-   Retours fournisseurs.
-   Historique.

## 6.9 Clients et fidélisation

-   Fiches clients.
-   Historique d'achat.
-   Crédit autorisé.
-   Soldes.
-   Paiements.
-   Retards.
-   Programme de fidélité.
-   Points et remises.

## 6.10 Finances

-   Revenus.
-   Dépenses.
-   Catégories.
-   Comptes de trésorerie.
-   Dettes.
-   Créances.
-   Règlements.
-   Coût des marchandises vendues.
-   Marges.
-   Résultat estimé.
-   Rapports.

TopPos doit être présenté comme un outil de gestion financière
commerciale, pas comme un logiciel de comptabilité réglementaire
complet.

## 6.11 Caisses

-   Ouverture.
-   Fond initial.
-   Affectation du caissier.
-   Entrées et sorties.
-   Dépenses de caisse.
-   Clôture.
-   Comptage physique.
-   Écarts.
-   Rapport.
-   Historique.

## 6.12 Rapports

-   Ventes par période.
-   Ventes par employé.
-   Ventes par succursale.
-   Ventes par produit et catégorie.
-   Paiements.
-   Retours.
-   Stocks.
-   Achats.
-   Dépenses.
-   Créances et dettes.
-   Sessions de caisse.
-   Export PDF, CSV et XLSX.

## 6.13 Extensions sectorielles

Le noyau commercial doit rester commun. Les fonctions propres aux
secteurs sont des extensions activables.

-   Boutique : tailles, couleurs, variantes.
-   Supermarché : scan rapide, rayons, pesée compatible.
-   Pharmacie : lots, expiration et traçabilité.
-   Restaurant : tables, commandes, cuisine, additions.
-   Quincaillerie : unités, dimensions, longueurs.
-   Grossiste : prix par quantité et tarifs de gros.
-   Hôtel : chambres et facturation, en phase ultérieure.

Ne pas intégrer toutes ces extensions dans la première version. Prévoir
des interfaces et modèles extensibles sans alourdir la caisse standard.

------------------------------------------------------------------------

# 7. MODÈLE DE DONNÉES

Concevoir un schéma relationnel normalisé et documenté. Les noms peuvent
évoluer si une meilleure convention est justifiée, mais les relations et
règles métier doivent être préservées.

Tables principales à prévoir :

## Organisation

-   tenants
-   businesses
-   branches
-   devices

## Identité et sécurité

-   users
-   memberships
-   roles
-   permissions
-   role_permissions
-   user_permissions
-   refresh_sessions
-   audit_logs

## Catalogue

-   products
-   categories
-   brands
-   product_variants
-   units
-   barcodes
-   price_lists

## Stocks

-   inventories
-   stock_movements
-   stock_transfers
-   stock_transfer_items
-   stock_counts
-   stock_count_items
-   stock_lots

## Ventes et paiements

-   sales
-   sale_items
-   sale_taxes
-   payments
-   payment_methods
-   sale_returns
-   sale_return_items
-   refunds
-   cash_registers
-   cash_sessions
-   cash_movements

## Clients et fournisseurs

-   customers
-   customer_ledger_entries
-   suppliers
-   supplier_ledger_entries

## Achats

-   purchase_orders
-   purchase_order_items
-   purchases
-   purchase_items
-   purchase_payments

## Finances

-   expense_categories
-   expenses
-   financial_accounts
-   financial_transactions
-   exchange_rates

## Synchronisation

-   sync_operations
-   sync_batches
-   sync_cursors
-   device_sync_states
-   conflict_records

## Administration centrale des installations

-   client_companies
-   installations
-   installation_licenses
-   license_events
-   installation_modules
-   support_records

## Extensions

-   dining_tables
-   restaurant_orders
-   restaurant_order_items
-   kitchen_tickets

## Règles de données

1.  Utiliser des UUID.
2.  Toute donnée commerciale appartient à un tenant.
3.  Les données liées à un magasin possèdent un `branch_id`.
4.  Utiliser `timestamptz` et conserver les dates en UTC.
5.  Utiliser `numeric` ou des unités monétaires entières pour les
    montants, jamais `float` ou `double` pour l'argent.
6.  Enregistrer le code devise sur chaque transaction.
7.  Conserver le taux de change appliqué et son instantané.
8.  Utiliser des contraintes uniques et des clés étrangères.
9.  Prévoir des index adaptés aux requêtes fréquentes.
10. Ne pas supprimer physiquement les ventes, paiements ou mouvements
    validés.
11. Prévoir des champs de version ou de mise à jour pour la
    synchronisation.
12. Écrire des migrations réversibles lorsque cela est raisonnablement
    possible.
13. Ne pas supposer qu'un `tenant_id` envoyé par le mobile est digne de
    confiance : le serveur doit le vérifier à partir de l'identité et de
    l'appartenance authentifiées.

------------------------------------------------------------------------

# 8. RÈGLES MÉTIER CRITIQUES

## 8.1 Argent et devises

-   Ne jamais calculer l'argent avec des nombres flottants.
-   Chaque vente utilise une devise explicite.
-   Le taux de change est enregistré dans la transaction.
-   Les anciennes transactions ne sont pas recalculées avec un nouveau
    taux.
-   Les arrondis sont définis et testés.
-   Les paiements combinés doivent être équilibrés.
-   Les montants remboursés ne peuvent pas dépasser les montants
    encaissés et remboursables.

## 8.2 Ventes

Une vente validée doit enregistrer atomiquement : - L'en-tête de
vente. - Les lignes. - Les taxes et remises. - Les paiements ou soldes
dus. - Les mouvements de stock. - Les écritures de caisse nécessaires. -
L'événement d'audit.

Si une étape critique échoue, la transaction doit être annulée côté
serveur. En local, l'opération doit rester cohérente et être marquée
pour synchronisation.

## 8.3 Retours et remboursements

Un retour doit référencer la vente d'origine et les articles concernés.
Les quantités retournées ne peuvent pas dépasser les quantités
éligibles. Le remboursement doit être traçable et respecter les
permissions.

## 8.4 Stock

Les mouvements sont la source de vérité. Le solde peut être matérialisé
pour accélérer les lectures, mais doit pouvoir être rapproché du journal
des mouvements.

## 8.5 Crédit client

Une vente à crédit crée une créance. Un règlement diminue le solde dû.
Chaque mouvement doit être historisé.

## 8.6 Audit

Journaliser au minimum : - Connexions et révocations. - Changements de
permissions. - Changements de prix. - Ajustements de stock. -
Annulations. - Retours et remboursements. - Ouvertures et clôtures de
caisse. - Modifications de paramètres financiers.

------------------------------------------------------------------------

# 9. API REST

Utiliser une version d'API, par exemple `/api/v1`.

Groupes d'endpoints à documenter : - `/auth` - `/tenants` -
`/businesses` - `/branches` - `/users` - `/roles` - `/products` -
`/categories` - `/inventory` - `/sales` - `/payments` - `/returns` -
`/customers` - `/suppliers` - `/purchases` - `/expenses` -
`/cash-registers` - `/reports` - `/sync` - `/admin/clients` - `/admin/installations` - `/admin/licenses`

Exigences : - DTO validés. - Pagination. - Filtres explicites. - Codes
HTTP cohérents. - Erreurs structurées. - Authentification et
autorisation. - Idempotence sur les opérations sensibles. -
Documentation OpenAPI/Swagger. - Limitation de débit sur les endpoints
exposés. - Journalisation sans données sensibles.

L'endpoint de synchronisation doit accepter des lots d'opérations
identifiées, retourner le résultat individuel de chaque opération et
fournir un curseur de téléchargement des changements distants.

------------------------------------------------------------------------

# 10. INTERFACE ET EXPÉRIENCE UTILISATEUR

Concevoir d'abord pour Android, avec une interface adaptative aux
téléphones et tablettes.

## Navigation principale suggérée

-   Accueil
-   Caisse
-   Produits
-   Stocks
-   Ventes
-   Clients
-   Achats
-   Finances
-   Rapports
-   Paramètres

La navigation doit s'adapter aux permissions. Le caissier ne doit pas
voir des sections auxquelles il n'a pas accès.

## Écran de caisse

Priorités : - Accès rapide au scan et à la recherche. - Catégories
visibles. - Panier toujours lisible. - Total clairement affiché. -
Bouton d'encaissement accessible. - Actions essentielles utilisables au
tactile. - État de connexion et de synchronisation visible. -
Confirmation avant les opérations irréversibles.

## Design system

Créer un système cohérent : - Palette de couleurs centralisée. -
Typographie lisible. - Espacements et rayons cohérents. - Composants
réutilisables. - États de chargement, vide, erreur et hors ligne. -
Accessibilité et contrastes. - Thème clair et thème sombre si cela ne
retarde pas les fonctions essentielles.

Ne pas multiplier les styles ou créer des écrans visuellement différents
sans raison.

------------------------------------------------------------------------

# 11. IMPRESSION ET PÉRIPHÉRIQUES

Prévoir une couche d'abstraction pour : - Imprimantes thermiques 58
mm. - Imprimantes thermiques 80 mm. - ESC/POS. - Bluetooth. - USB OTG. -
Imprimantes réseau, si compatibles. - Scanner de codes-barres
USB/Bluetooth. - Tiroir-caisse compatible.

Les ventes et reçus doivent rester consultables même si l'imprimante
n'est pas connectée. L'impression ne doit pas être une condition de
validation d'une vente.

Documenter les appareils réellement testés. Ne pas annoncer une
compatibilité universelle sans tests matériels.

------------------------------------------------------------------------

# 12. SÉCURITÉ

-   HTTPS obligatoire.
-   Hachage robuste des mots de passe côté serveur.
-   JWT de courte durée et refresh tokens révocables.
-   Stockage sécurisé des tokens sur Android.
-   Contrôle d'accès côté API.
-   Isolation des tenants.
-   Validation stricte des entrées.
-   Protection contre les injections.
-   Rate limiting.
-   Journaux sans secrets.
-   Chiffrement des données locales sensibles.
-   Sauvegardes chiffrées et testées.
-   Révocation d'appareils.
-   Gestion des sessions.
-   Politique de conservation et d'export des données.

Ne jamais inclure de clé secrète dans l'APK. Les clés serveur restent
exclusivement dans les variables d'environnement Vercel ou dans le
gestionnaire de secrets approprié.

------------------------------------------------------------------------

# 13. GITHUB ET CI/CD

Créer des dépôts séparés :

1.  `toppos-mobile` --- application Flutter Android.
2.  `toppos-backend` --- API NestJS.
3.  `toppos-docs` --- documentation, décisions d'architecture et
    spécifications, si nécessaire.

## GitHub Actions — Flutter Web et Android

À chaque pull request :
- `flutter pub get`
- formatage et analyse Dart
- tests unitaires
- tests de widgets
- build Flutter Web de vérification
- build Android de vérification

Sur une version validée :
- build Web de production
- déploiement de la version Web sur Vercel
- build APK de distribution de test
- build AAB pour publication Android
- archivage des artefacts
- signature Android via secrets sécurisés uniquement

Le déploiement Web et la publication Android doivent être des étapes distinctes. Un échec de publication Android ne doit pas provoquer un déploiement Web non validé, et inversement.

## Environnements

-   Development.
-   Preview/Staging.
-   Production.

Utiliser des bases Neon séparées ou des branches Neon adaptées à chaque
environnement. Ne jamais utiliser les données de production dans les
tests ordinaires.

------------------------------------------------------------------------

# 14. PLAN DE DÉVELOPPEMENT

Construire TopPos en phases. Chaque phase doit produire un livrable
testable.

## Phase 0 --- Analyse et fondations

-   Examiner les dépôts.
-   Créer les conventions de code.
-   Définir les décisions d'architecture.
-   Configurer Flutter.
-   Configurer NestJS.
-   Configurer Neon.
-   Configurer Vercel.
-   Configurer GitHub Actions.
-   Préparer les environnements.

Livrable : squelette compilable, déployable et documenté.

## Phase 1 --- Identité et multi-tenant

-   Authentification.
-   Entreprises.
-   Succursales.
-   Utilisateurs.
-   Rôles et permissions.
-   Appareils.

Livrable : plusieurs entreprises isolées peuvent utiliser la plateforme.

## Phase 2 --- Catalogue et stocks

-   Produits.
-   Catégories.
-   Variantes.
-   Codes-barres.
-   Inventaires.
-   Mouvements.
-   Ajustements.
-   Fournisseurs de base.

Livrable : catalogue et stock fonctionnels.

## Phase 3 --- Caisse et ventes

-   Interface POS.
-   Panier.
-   Taxes.
-   Remises.
-   Paiements.
-   Reçus.
-   Sessions de caisse.
-   Historique.
-   Retours et remboursements.

Livrable : caisse utilisable en conditions réelles connectées.

## Phase 4 --- Offline-first

-   SQLite/Drift.
-   Repositories locaux.
-   File d'opérations.
-   Synchronisation.
-   Idempotence.
-   Conflits.
-   Reprise après crash.
-   Indicateurs de synchronisation.
-   Impression hors ligne.

Livrable : opérations essentielles hors ligne testées et fiables.

## Phase 5 --- Clients, achats et finances

-   Clients.
-   Crédits.
-   Fournisseurs.
-   Achats.
-   Dépenses.
-   Dettes et créances.
-   Rapports financiers.

Livrable : gestion commerciale intégrée.

## Phase 6 --- Rapports et administration

-   Tableau de bord.
-   Rapports détaillés.
-   Exports.
-   Audit.
-   Paramètres.
-   Notifications.

Livrable : administration du commerce.

## Phase 7 --- Administration centrale et licences

-   Super Admin réservé à l'éditeur.
-   Enregistrement manuel des entreprises clientes.
-   Suivi et gestion des installations privées.
-   Création, activation, renouvellement, suspension et révocation des licences.
-   Attribution des modules et limites contractuels.
-   Journal d'audit des interventions de l'éditeur.
-   Aucun parcours d'inscription ou d'installation en libre-service.

Livrable : contrôle centralisé de toutes les installations TopPos.

## Phase 8 --- Extensions sectorielles

Développer et tester séparément les modules boutique, supermarché,
restaurant, pharmacie, quincaillerie et grossiste.

Livrable : extensions activables.

## Phase 9 --- Stabilisation et publication

-   Tests de sécurité.
-   Tests de charge.
-   Tests offline prolongés.
-   Tests sur plusieurs appareils.
-   Tests de restauration.
-   Documentation utilisateur.
-   APK/AAB.
-   Publication.

Livrable : version stable.

------------------------------------------------------------------------

# 15. CRITÈRES D'ACCEPTATION

Une phase n'est terminée que si :

1.  Le code compile.
2.  Les tests passent.
3.  Les permissions sont vérifiées.
4.  L'isolation multi-tenant est testée.
5.  Les erreurs sont gérées.
6.  Les états de chargement et d'absence de données existent.
7.  La documentation est mise à jour.
8.  Les migrations sont présentes si nécessaire.
9.  Les données ne sont pas perdues lors d'une interruption.
10. Le comportement hors ligne est documenté.
11. Aucun secret n'est présent dans le dépôt.
12. Le résultat est démontré par des tests reproductibles.

## Critères de sortie de la première version commerciale

-   L'application Web est accessible depuis un navigateur moderne et son interface est responsive.
-   L'application Android s'installe et fonctionne sur les appareils pris en charge.
-   Une entreprise peut être créée.
-   Un propriétaire peut ajouter des employés.
-   Les produits et stocks peuvent être gérés.
-   Une vente peut être effectuée.
-   Les paiements sont enregistrés correctement.
-   Un reçu peut être consulté et imprimé.
-   Les ventes hors ligne sont conservées.
-   La synchronisation reprend après une interruption.
-   Une répétition de synchronisation ne crée aucun doublon.
-   Les rapports sont cohérents avec les transactions.
-   Les données d'une entreprise sont inaccessibles aux autres.

------------------------------------------------------------------------

# 16. DOCUMENTATION À MAINTENIR

Créer et tenir à jour :

``` text
docs/
├── PRODUCT_OVERVIEW.md
├── ARCHITECTURE.md
├── DATABASE_SCHEMA.md
├── DATABASE_MIGRATIONS.md
├── API_REFERENCE.md
├── AUTH_AND_PERMISSIONS.md
├── OFFLINE_FIRST.md
├── SYNC_PROTOCOL.md
├── BUSINESS_RULES.md
├── TEST_STRATEGY.md
├── DEPLOYMENT.md
├── SECURITY.md
├── CHANGELOG.md
└── DECISIONS/
    ├── ADR-001-architecture.md
    ├── ADR-002-database.md
    └── ADR-003-offline-sync.md
```

Documenter chaque décision technique importante avec un ADR
(Architecture Decision Record) : contexte, options, décision,
conséquences.

------------------------------------------------------------------------

# 17. MÉTHODE DE TRAVAIL AVEC CLAUDE CODE

À chaque nouvelle session :

1.  Lire ce fichier `MASTERPROMPT.md`.
2.  Lire les documents techniques pertinents.
3.  Examiner le code et les tests existants.
4.  Identifier la phase actuelle.
5.  Résumer l'état réel du projet.
6.  Proposer une tâche limitée et vérifiable.
7.  Implémenter uniquement cette tâche.
8.  Exécuter les tests et analyses.
9.  Corriger les régressions.
10. Mettre à jour la documentation.
11. Résumer les fichiers créés ou modifiés, les tests exécutés et les
    limites restantes.

Ne pas commencer une phase suivante si la phase actuelle présente des
défauts bloquants.

## Format de compte rendu

À la fin de chaque tâche, fournir :

-   Objectif.
-   Fonctionnalités réalisées.
-   Fichiers créés.
-   Fichiers modifiés.
-   Migrations ajoutées.
-   Tests exécutés et résultats.
-   Points non terminés.
-   Risques connus.
-   Prochaine tâche recommandée.

Si un test n'a pas été exécuté, le dire explicitement. Ne jamais
présenter un test non exécuté comme réussi.

------------------------------------------------------------------------

# 18. PREMIÈRE MISSION À EXÉCUTER

**Ne commence pas par coder tous les modules.**

La première mission consiste à :

1.  Examiner les dépôts et l'environnement de travail.
2.  Vérifier la compatibilité réelle de NestJS avec le déploiement
    serverless Vercel choisi.
3.  Créer la structure initiale des projets Flutter et NestJS.
4.  Définir les conventions de code et les environnements.
5.  Concevoir le premier schéma multi-tenant.
6.  Configurer la connexion Neon sans exposer les secrets.
7.  Créer une première route de santé API.
8.  Configurer les workflows GitHub Actions de test.
9.  Produire les documents `ARCHITECTURE.md`, `DATABASE_SCHEMA.md` et
    `DEPLOYMENT.md`.
10. Exécuter les tests et démontrer le déploiement de l'API.

À la fin, présenter les résultats et attendre la validation avant de
passer à l'authentification et aux modules métier.

------------------------------------------------------------------------

# 19. DIRECTIVE FINALE

Construis **TopPos** comme un produit commercial réel, pas comme une
démonstration.

La fiabilité des ventes, la cohérence financière, la protection des
données, l'isolation des entreprises et le fonctionnement hors connexion
sont prioritaires sur la quantité de fonctionnalités.

Chaque module doit être maintenable, testable, documenté et conçu pour
évoluer.

Ne sacrifie jamais l'intégrité des données pour accélérer le
développement.

**Fin du Master Prompt TopPos.**
