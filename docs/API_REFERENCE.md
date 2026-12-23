# Référence API — Phase 1

Préfixe : `/api/v1`. Authentification : `Authorization: Bearer <jeton d'accès>`. Le tenant provient du
jeton, **jamais** du corps ni de l'URL. Les champs inconnus du corps sont refusés (400). Erreurs :
`{ "error": { "code", "message", "statusCode", "requestId" } }`.

| Méthode | Route | Permission | Remarque |
| --- | --- | --- | --- |
| POST | `/auth/login` | public | `{tenant, email, password, device?}` → jetons + profil ; 30/min par adresse |
| POST | `/auth/refresh` | public | `{refreshToken}` → nouveaux jetons (rotation) ; 30/min |
| POST | `/auth/logout` | connecté | ferme la session courante |
| GET | `/auth/me` | connecté | profil, rôle, permissions effectives |
| POST | `/auth/change-password` | connecté | révoque les autres sessions |
| GET | `/users` | `users.manage` | pagination `page`, `pageSize` |
| POST | `/users` | `users.manage` | renvoie `temporaryPassword` une seule fois |
| PATCH | `/users/:id` | `users.manage` | rôle, succursale, statut `active|suspended` |
| POST | `/users/:id/reset-password` | `users.manage` | nouveau mot de passe temporaire |
| POST | `/users/:id/revoke-sessions` | `users.manage` | |
| GET | `/roles`, `/permissions` | `users.manage` | |
| POST | `/roles` | `roles.manage` | rôle personnalisé `custom_<slug>` |
| PUT | `/roles/:id/permissions` | `roles.manage` | ⊆ permissions de l'appelant ; `owner` immuable |
| DELETE | `/roles/:id` | `roles.manage` | rôle personnalisé sans membre |
| GET | `/branches` | connecté | |
| POST/PATCH | `/branches`, `/branches/:id` | `branches.manage` | `version` requise (409 `version_conflict`) |
| GET | `/business` | connecté | |
| PATCH | `/business` | `settings.manage` | `version` requise ; devise de base immuable |
| GET | `/devices` | `devices.manage` | |
| POST | `/devices/:id/revoke` | `devices.manage` | idempotent |
| POST | `/devices/:id/reactivate` | `devices.manage` | idempotent ; respecte la limite d'appareils du contrat |
| GET | `/audit-logs` | `audit.view` | filtres `action`, `entityType`, `entityId` |
| GET | `/health`, `/health/ready` | public | |

Codes d'erreur métier : `invalid_credentials`, `account_locked` (429), `device_revoked`,
`password_change_required` (403), `invalid_current_password`, `weak_password`, `invalid_refresh_token`,
`privilege_escalation`, `role_immutable`, `role_in_use`, `role_exists`, `email_taken`,
`branch_code_taken`, `version_conflict`.

## Permissions (catalogue, 24)
`sales.view/create/refund/cancel`, `products.view/create/edit/edit_price`, `inventory.view/adjust`,
`purchases.manage`, `expenses.manage`, `customers.manage`, `customers.view`, `sales.credit`, `cash.manage`, `reports.view`,
`users.manage`, `roles.manage`, `branches.manage`, `devices.manage`, `settings.manage`, `audit.view`.
Rôles système créés par entreprise : owner, admin, manager, cashier, storekeeper, accountant, waiter
(définis dans `backend/src/access/catalog.ts`, identiques à la migration — vérifié par test).

## Catalogue et stocks (Phase 2)
Quantités et prix : **chaînes décimales** (`"12.500"`). Écritures de stock : en-tête optionnel `Idempotency-Key`.

| Méthode | Route | Permission | Notes |
|---|---|---|---|
| GET | `/units`, `/categories`, `/brands`, `/suppliers` | `products.view` | |
| POST/PATCH | `/units`, `/categories[/:id]`, `/brands[/:id]` | `products.edit` | `version` requise en PATCH |
| POST/PATCH | `/suppliers[/:id]` | `purchases.manage` | |
| GET | `/products`, `/products/:id` | `products.view` | filtres `q`, `categoryId`, pagination |
| POST | `/products` | `products.create` | avec `variants[]` |
| PATCH | `/products/:id` | `products.edit` | `version` requise |
| POST | `/products/:id/variants` | `products.create` | |
| PATCH | `/variants/:id` | `products.edit` (+ `products.edit_price` pour les prix) | |
| GET | `/variants/lookup?code=` | `products.view` | code-barres ou SKU exact |
| POST/DELETE | `/variants/:id/barcodes[/:barcodeId]` | `products.edit` | |
| POST | `/stock/movements` | `inventory.adjust` | 201 créé / 200 rejeu |
| GET | `/stock/movements`, `/stock/balances`, `/stock/alerts` | `inventory.view` | |
| GET | `/stock/valuation`, `/stock/reconciliation` | `reports.view` / `inventory.view` | |
| POST/GET | `/stock-counts`, `/stock-counts/:id` | `inventory.adjust` / `inventory.view` | |
| PUT | `/stock-counts/:id/items` | `inventory.adjust` | |
| POST | `/stock-counts/:id/close`, `/cancel` | `inventory.adjust` | |

Codes d'erreur : `unit_code_taken`, `category_name_taken`, `brand_name_taken`, `supplier_name_taken`, `sku_taken`,
`barcode_taken`, `insufficient_stock` (409), `initial_stock_exists`, `stock_not_tracked`, `quantity_must_be_integer`,
`direction_required`, `reason_required`, `invalid_quantity`, `invalid_idempotency_key`, `idempotency_conflict` (422),
`branch_forbidden` (403), `branch_inactive`, `count_already_open`, `count_not_open`, `permission_denied` (403).

## Caisse et ventes (Phase 3)

Montants : chaînes décimales (2 décimales). `Idempotency-Key` **obligatoire** sur `POST /sales` et `POST /sales/:id/returns` (201 créé / 200 rejeu).

| Méthode | Route | Permission | Notes |
|---|---|---|---|
| GET/POST/PATCH | `/payment-methods[/:id]` | `sales.view` / `settings.manage` | |
| POST | `/cash-sessions` | `cash.manage` | ouverture, fonds de caisse |
| GET | `/cash-sessions`, `/cash-sessions/current`, `/cash-sessions/:id` | `cash.manage` | rapport : espèces attendues |
| POST | `/cash-sessions/:id/movements` | `cash.manage` | dépôt / retrait / dépense, motif obligatoire |
| POST | `/cash-sessions/:id/close` | `cash.manage` | comptage, écart |
| POST | `/sales` | `sales.create` | remise : `sales.discount` |
| GET | `/sales`, `/sales/:id` | `sales.view` | reçu complet |
| POST | `/sales/:id/void` | `sales.cancel` | |
| POST | `/sales/:id/returns` | `sales.refund` | réponse : `creditReduction` (créance réduite en premier, ventes à crédit) et `cashRefund` (reste remboursé) |

Codes d'erreur : `no_open_session`, `session_already_open`, `session_closed`, `insufficient_cash`, `payment_insufficient`,
`change_requires_cash`, `amount_precision`, `invalid_amount`, `total_must_be_positive`, `discount_conflict`, `discount_too_high`,
`no_wholesale_price`, `sale_already_voided`, `sale_has_returns`, `sale_voided`, `return_exceeds_sold`, `refund_exceeds_paid`,
`refund_must_be_positive`, `duplicate_line`, `payment_method_code_taken`, `payment_method_inactive`,
`idempotency_key_required`, `idempotency_conflict` (422), `insufficient_stock` (409).

## Synchronisation hors ligne (Phase 4)
Détail : `docs/SYNC_PROTOCOL.md`. Permission `sales.create` pour les deux routes ; `tenantId` toujours déduit du jeton.

| Route | Rôle |
| --- | --- |
| `POST /sync/push` | envoie 1 à 50 opérations `sale.create` ; HTTP 200 avec un résultat par opération (`synced`, `needs_review`, `failed`, `retry`) |
| `GET /sync/pull?cursor=&limit=&branchId=&lastOp=` | catalogue incrémental (sans prix d'achat), catégories, moyens de paiement, soldes, entreprise/succursale, `cursor`, `hasMore`, `serverTime`, `dataEpoch`, `lostOperations` |

Codes généraux : `server_busy` (503, avec `Retry-After`), `payload_too_large` (413), `invalid_characters` (400).
Codes : `device_required` (400, jeton sans appareil), `invalid_payload`, `operation_too_old`, `operation_owned_by_other_device`
(dans les résultats), `branch_forbidden` (403). Le reçu d'une vente synchronisée expose `occurredAt` (instant réel de la vente).

## Clients, achats, dépenses, trésorerie (Phase 5)
Détail et décisions : ADR-008. Montants en **chaînes décimales** ; `Idempotency-Key` obligatoire sur toutes les écritures d'argent
(201 à la création, 200 au rejeu, 422 `idempotency_conflict` si le contenu diffère).

| Route | Permission | Rôle |
| --- | --- | --- |
| `GET/POST /customers`, `GET/PATCH /customers/:id` | `customers.view` / `customers.manage` | clients, `creditLimit`, `balance` (dû), `availableCredit`, version optimiste |
| `GET /customers/:id/ledger` | `customers.view` | journal (`sale_credit`, `payment`, `void_credit`, `adjustment`) et solde |
| `POST /customers/:id/payments` | `customers.view` (+ `cash.manage` pour les espèces) | règlement ≤ solde dû ; espèces → caisse ouverte, autre moyen → `accountId` |
| `POST /sales` (+ `customerId`, `onCredit`) | `sales.create` (+ `sales.credit`) | paiement partiel ou nul si `onCredit` ; reste → créance ; reçu : `creditAmount`, `customer` |
| `GET/POST /finance/accounts`, `PATCH …/:id` | `reports.view` / `expenses.manage` | comptes de trésorerie, solde = ouverture + mouvements |
| `GET/POST /expense-categories`, `PATCH …/:id` | `expenses.manage` | catégories |
| `GET/POST /expenses`, `POST /expenses/:id/void` | `expenses.manage` | dépenses (débit d'un compte), annulation unique |
| `GET/POST /purchases`, `GET /purchases/:id` | `purchases.manage` | achat : lignes, stock, dette, paiements à la réception, `updateCostPrice` |
| `POST /purchases/:id/payments` | `purchases.manage` | règlement du reste dû (≤ reste) |
| `POST /purchases/:id/returns`, `POST /purchases/:id/void` | `purchases.manage` | retour partiel / annulation (motif obligatoire, `Idempotency-Key`, `refundAccountId` si remboursement) ; erreurs `return_exceeds_purchased`, `refund_account_required`, `purchase_voided`, `insufficient_stock` |
| `GET/POST /purchase-orders`, `GET …/:id`, `POST …/:id/send\|cancel\|receive` | `purchases.manage` | bons de commande ; `receive` crée l'achat (`Idempotency-Key`) |
| `POST/GET /finance/transfers` | `expenses.manage` / `reports.view` | virement entre comptes (`insufficient_funds`, `same_account`) |
| `POST/GET /stock-transfers`, `GET /stock-transfers/:id` | `inventory.adjust` / `inventory.view` | transfert immédiat entre succursales |
| `GET /supplier-balances`, `GET /suppliers/:id/ledger` | `purchases.manage` | dettes fournisseurs |
| `GET /finance/summary?from&to&branchId` | `reports.view` | synthèse de gestion (voir ADR-008 §8) |

Codes : `customer_required`, `credit_not_allowed`, `credit_limit_exceeded`, `customer_inactive`, `credit_sale_return_unsupported`,
`payment_exceeds_balance`, `payment_exceeds_due`, `payment_exceeds_total`, `nothing_due`, `account_required`, `account_inactive`,
`account_currency_mismatch`, `account_name_taken`, `category_name_taken`, `expense_already_voided`, `duplicate_item`, `payment_required`.

## Rapports et administration (Phase 6, lecture seule)

Tous : `reports.view`, filtres `from`/`to` (jours dans le fuseau du commerce, bornes incluses), `branchId`, `format=json|csv|xlsx|pdf`. Réponse commune :
`{ title, currency, period, columns, rows, totals, truncated, notes }` (montants en chaînes décimales).

| Route | Paramètres | Contenu |
|---|---|---|
| `GET /reports/sales` | `groupBy=day\|cashier\|branch\|product\|category\|payment` | ventes terminées ; paiements : encaissé − monnaie rendue |
| `GET /reports/returns` | période | retours par jour (date du retour) |
| `GET /reports/stock` | `branchId`, `lowOnly=true` | quantité, seuil, valeur au coût |
| `GET/PUT /loyalty/program` | `customers.view` / `settings.manage` | programme de fidélité (`spendPerPoint`, `pointValue`, `enabled`) ; crée/active le moyen de paiement `loyalty` |
| `GET/POST /exchange-rates`, `GET /exchange-rates/history` | `sales.create` / `settings.manage` | taux de change (ajout seul) ; `currency` optionnel sur `payments[]` des ventes et achats, sur les règlements d'achat et les dépenses : converti au dernier taux ; erreur `rate_missing` |
| `GET /customers/:id/loyalty`, `POST …/loyalty/adjust` | `customers.view` / `customers.manage` | solde, historique, ajustement (motif obligatoire) ; erreurs `insufficient_points`, `loyalty_amount_invalid`, `loyalty_disabled` |
| `GET /reports/aged-debts` | `kind=customers\|suppliers`, `asOf` | balance âgée (FIFO), tranches 0–30/31–60/61–90/>90 j |
| `GET /reports/purchases` | `groupBy=day\|supplier` | total, retourné, payé net, reste dû |
| `GET /reports/expenses` | `groupBy=category\|day` | dépenses enregistrées (annulées exclues) |
| `GET /reports/debts` | `kind=customers\|suppliers` | soldes dus (sans balance âgée) |
| `GET /reports/cash-sessions` | période | sessions : ventes, fond, attendu/compté/écart |
| `GET /reports/dashboard` | `date`, `branchId` | KPI du jour, 7 jours, top articles, stock bas, caisses ouvertes |
| `GET /notifications` | — | alertes calculées (pas d'état lu/non lu) |
| `GET /audit-logs` | `audit.view` | journal (existant) |
| `GET/PATCH /business` | `settings.manage` pour PATCH | paramètres (existant) |

Codes : `branch_forbidden` (403) ; paramètre invalide → 400.


## Administration centrale et licences (Phase 7)

### Côté commerce
- `GET /license/status` — état de la licence relu côté serveur (`state`, `valid`, `expiresAt`, `offlineGraceHours`, `limits`, `modules`, `validatedAt`). Accessible même licence inactive, comme `auth/me` et `auth/logout`. `auth/login`, `auth/refresh` et `auth/me` renvoient aussi `profile.license`.
- Toute autre route répond **403 `license_inactive`** (champ `licenseState` : `expired`, `suspended`, `revoked`, `draft`, `none`, `not_started`, `installation_suspended`, `installation_inactive`) si l'installation/la licence n'est pas valide, **403 `license_limit_reached`** (`limit`, `max`) au-delà d'un plafond, **403 `module_disabled`** (`module`) pour un module hors contrat.

### Côté éditeur (`/admin/*`, jeton d'audience plateforme)
| Route | Rôle |
| --- | --- |
| `POST /admin/auth/login`, `GET /admin/auth/me`, `POST /admin/auth/change-password` | connexion (5/min ; champ `code` si MFA, sinon 401 `mfa_required`), profil, changement de mot de passe (obligatoire au 1er accès) |
| `POST /admin/auth/mfa/{setup,enable,disable}` | double authentification TOTP (secret + `otpauthUri`, confirmation par code, désactivation mot de passe + code) |
| `POST /admin/licenses/:id/rotate-key` | réémet la clé de licence (affichée une fois) |
| `GET/POST /admin/clients`, `GET/PATCH /admin/clients/:id` | dossiers clients |
| `GET/POST /admin/installations`, `GET /admin/installations/:id` | liste/détail (licences, modules, support, dernière validation, version) ; `POST` prépare l'installation (mot de passe temporaire du propriétaire renvoyé **une fois**) |
| `POST /admin/installations/:id/{activate,suspend,reactivate,decommission}` | cycle de vie (`decommission` archive l'entreprise et révoque les sessions) |
| `PUT /admin/installations/:id/modules`, `PUT …/version`, `POST …/support` | modules contractuels, version déployée, suivi support/mise à jour/sauvegarde |
| `GET/POST /admin/licenses`, `PATCH /admin/licenses/:id` | création (clé `TP-…` renvoyée **une fois**), limites, tolérance hors ligne, formule |
| `POST /admin/licenses/:id/{activate,renew,suspend,revoke}`, `GET …/events` | cycle de vie et historique ; 409 `active_license_exists` |
| `GET /admin/audit?installationId=&limit=` | journal d'audit de l'éditeur |
Erreurs : 401 sans jeton éditeur (un jeton de commerce est refusé), 403 `password_change_required`, 400 `invalid_transition`/`invalid_period`.

## Extensions sectorielles (Phase 8)
Toute route répond 403 `module_disabled` si l'extension n'est pas au contrat.

| Extension | Route | Permission | Rôle |
|---|---|---|---|
| boutique | `GET/POST /boutique/products/:id/matrix` | `products.view` / `products.create` | grille de variantes et stock ; génération |
| boutique | `PUT /boutique/variants/:id/options` | `products.edit` | caractéristiques d'une variante |
| supermarket | `GET/POST /supermarket/aisles`, `PATCH …/:id` | `products.view` / `products.edit` | rayons |
| supermarket | `PUT …/aisles/:id/products`, `DELETE …/products/:productId` | `products.edit` | placement |
| supermarket | `GET /supermarket/scale`, `PUT …/scale/formats`, `PUT …/variants/:id/plu` | `products.view` / `settings.manage` / `products.edit` | balance |
| supermarket | `GET /supermarket/scan/:code` | `products.view` | résolution d'un code |
| pharmacy | `GET /pharmacy/lots`, `GET …/:id/trace` | `inventory.view` | lots, traçabilité |
| pharmacy | `PATCH /pharmacy/lots/:id` | `inventory.adjust` | blocage, correction de date (motif) |
| pharmacy | `PUT /pharmacy/products/:id/lot-tracking` | `products.edit` + `inventory.adjust` | suivi par lots |
| hardware, wholesale | `GET/POST /sale-units`, `PATCH …/:id` | `products.view` / `products.edit` (prix : `products.edit_price`) | conditionnements |
| hardware | `PUT /hardware/products/:id/measure` | `products.edit` | `length`, `area` ou `null` |
| wholesale | `GET/PUT /wholesale/variants/:id/tiers` | `products.view` / `products.edit_price` | paliers (prix décroissants) |
| wholesale | `PUT /wholesale/customers/:id/price-group` | `customers.manage` + `products.edit_price` | `retail` ou `wholesale` |
| restaurant | `GET/POST /restaurant/tables`, `PATCH …/:id` | `sales.create` / `settings.manage` | tables |
| restaurant | `GET/POST /restaurant/orders`, `GET …/:id`, `POST …/:id/{items,send,move,cancel,bills}` | `sales.create` | commandes et additions (`Idempotency-Key` sur `bills`) |
| restaurant | `POST /restaurant/orders/:id/items/:itemId/cancel` | `sales.create` ; `sales.cancel` si déjà envoyé | annulation d'une ligne |
| restaurant | `GET /restaurant/kitchen`, `PATCH …/:id` | `kitchen.manage` | bons de cuisine |

- Vente : `lines[]` accepte `saleUnitId` ou `cut {length, width?, pieces}` ; `quantity` reste en unité de base.
- Articles suivis par lots : `lots [{lotNumber, expiryDate, quantity}]` obligatoire sur les entrées (mouvements, achats, réception d'un bon
  de commande avec `variantId`), `lotId` facultatif sur les sorties. `trackLots` figure sur les soldes, achats et bons de commande.
