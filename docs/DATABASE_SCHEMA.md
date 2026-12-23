# Schéma de base de données

> Statut : **Phase 0** — premier lot multi-tenant. Source de vérité : `backend/prisma/schema.prisma`
> et `backend/prisma/migrations/`. Mis à jour le 2026-12-17.

## 1. Conventions

| Règle | Application |
| --- | --- |
| Identifiants | UUID, générés par la base (`gen_random_uuid()`), sauf opérations de synchronisation (clé d'idempotence fournie par l'appareil) |
| Dates | `timestamptz` (UTC) |
| Montants | Aucune colonne monétaire dans ce lot. À venir : `numeric(19,4)` + code devise sur chaque transaction. Jamais de `float` |
| Appartenance | Toute donnée métier porte `tenant_id` |
| Intégrité inter-tenants | Clés étrangères **composites** `(tenant_id, id)` : une ligne ne peut pas référencer l'objet d'un autre tenant |
| Suppression | `ON DELETE RESTRICT` partout (sauf `role_permissions` → `roles` en cascade). Pas de suppression physique de données commerciales |
| Nommage | tables et colonnes en `snake_case` pluriel ; énumérations PostgreSQL natives |

## 2. Tables du lot Phase 0

```mermaid
erDiagram
  tenants ||--o{ businesses : possède
  tenants ||--o{ branches : possède
  businesses ||--o{ branches : contient
  branches ||--o{ devices : héberge
  tenants ||--o{ roles : définit
  roles ||--o{ role_permissions : accorde
  permissions ||--o{ role_permissions : catalogue
  users ||--o{ memberships : appartient
  tenants ||--o{ memberships : emploie
  roles ||--o{ memberships : attribue
  users ||--o{ refresh_sessions : ouvre
  devices ||--o{ sync_operations : émet
  tenants ||--o{ audit_logs : journalise
  tenants ||--o| installations : "est installé via"
  client_companies ||--o{ installations : commande
  installations ||--o{ installation_licenses : sous
  installation_licenses ||--o{ license_events : historise
  installations ||--o{ installation_modules : active
```

### Organisation
`tenants`, `businesses` (devise de base, fuseau, locale), `branches` (code unique par tenant),
`devices` (plateforme `android|web`, statut `pending|active|revoked`, révocation cohérente par CHECK).

### Identité et sécurité
`users` (**par entreprise** : `tenant_id`, RLS forcée, e-mail en minuscules unique par entreprise ; compteur d'échecs, verrouillage, `must_change_password`),
`memberships` (un par compte, FK composite `(tenant_id, user_id)` ; rôle + succursale optionnelle ; statut `invited|active|suspended`), `roles`, `permissions`
(catalogue global), `role_permissions`, `user_permissions` (exceptions individuelles),
`refresh_sessions` (hash du jeton uniquement), `audit_logs` (**append-only**).

### Synchronisation
`sync_operations` : une ligne par opération reçue d'un appareil. `UNIQUE (tenant_id, idempotency_key)`
garantit qu'une répétition ne peut jamais produire un second effet.

### Administration centrale (éditeur)
`client_companies`, `installations` (1-1 avec `tenants`), `installation_licenses` (hash de clé,
période, tolérance hors ligne, plafonds ; **une seule licence active** par installation),
`license_events` (**append-only**), `installation_modules`.
Depuis la Phase 7 (migration `20261230000000`) : RLS **FORCE** « plateforme » (`app_is_platform()`, GUC `app.platform`), plus
`platform_admins`, `platform_audit_logs` (ajout seul) et `support_records` (ajout seul). Un commerce ne lit que SA propre installation,
SA licence et SES modules (lecture seule). Colonnes ajoutées : `installation_licenses.plan_name/key_hint`, `installations.suspended_reason`.

## 3. Isolation : matrice RLS

| Table | RLS + FORCE | Politique |
| --- | :---: | --- |
| `tenants` | ✅ | `id = app_current_tenant_id()` |
| `businesses`, `branches`, `devices`, `roles`, `role_permissions`, `memberships`, `user_permissions`, `refresh_sessions`, `audit_logs`, `sync_operations` | ✅ | `tenant_id = app_current_tenant_id()` (lecture **et** écriture) |
| `users`, `permissions` | ❌ | données globales sans contenu commercial |
| `client_companies`, `installations`, `installation_licenses`, `license_events`, `installation_modules`, `support_records`, `platform_admins`, `platform_audit_logs` | ✅ | `app_is_platform()` ; lecture seule de SA ligne pour un commerce (`installations`, `installation_licenses`, `installation_modules`) |

Le contexte est fixé **par transaction** (`set_config('app.tenant_id', …, true)`) ; il ne peut pas
fuiter vers une autre requête du pool. **Sans contexte, aucune ligne n'est visible** (échec fermé).

Limites à connaître :

- les **superutilisateurs** PostgreSQL contournent toujours la RLS : l'API doit se connecter avec
  le rôle `toppos_app` (non propriétaire, `NOBYPASSRLS`), jamais avec le rôle des migrations ;
- RLS protège contre une **requête applicative oubliant son filtre**, pas contre un attaquant
  capable d'exécuter du SQL arbitraire avec le rôle applicatif ;
- **Connexion (Phase 1, ADR-004) :** le code entreprise est résolu par la politique de **lecture
  seule** `tenant_slug_lookup` sur `tenants` (tenant actif dont le slug égale `app.tenant_slug`).
  Aucune fonction `SECURITY DEFINER` : la RLS forcée s'applique aussi au propriétaire. La table
  `users` est soumise à la RLS comme les autres tables : l'API la lit dans le contexte du tenant
  résolu par le slug. Le catalogue `permissions` est en lecture seule pour `toppos_app`.

## 4. Journaux immuables

`audit_logs` et `license_events` : triggers `BEFORE UPDATE OR DELETE` et `BEFORE TRUNCATE` qui lèvent
une exception (même pour un superutilisateur), **et** privilèges `SELECT, INSERT` seulement pour
`toppos_app`. Testé dans `test/db/integrity.db-spec.ts`.

## 5. Contraintes CHECK notables

Devise `^[A-Z]{3}$`, slug de tenant, code de succursale, e-mail en minuscules, cohérence
révocation d'appareil, expiration de session > création, `attempts >= 0`, clé d'idempotence ≥ 8
caractères, période de licence cohérente, plafonds ≥ 0.

## 5bis. Phase 2 — catalogue et stocks
Tables `units, categories, brands, suppliers, products, product_variants, barcodes, inventories,
stock_movements, stock_counts, stock_count_items` : `tenant_id`, RLS forcée (`tenant_isolation`), FK composites
`(tenant_id, id)`. `stock_movements` en ajout seul (triggers + privilèges), CHECK de signe par type, delta ≠ 0.
Un seul inventaire ouvert par succursale (index unique partiel). Voir ADR-005.

## 5ter. Phase 3 — caisse et ventes
Tables `payment_methods, cash_sessions, cash_movements, sales, sale_lines, sale_payments, sale_returns,
sale_return_lines, document_sequences` : RLS forcée, FK composites. Ajout seul : `cash_movements`, `sale_lines`,
`sale_payments`, `sale_returns`, `sale_return_lines` ; `sales` ne tolère que le passage à `voided` (trigger
`sales_guard`). Une session ouverte par caissier et succursale (index unique partiel). CHECK de cohérence des
montants (`total = sous-total − remise + taxe`, `encaissé ≥ total`). Voir ADR-006.

## 6. Tables prévues (phases suivantes, non créées)

Catalogue (`products`, `categories`, `brands`, `product_variants`, `units`, `barcodes`,
`price_lists`), stocks (`stock_movements`, `inventories`, …), ventes et paiements (`sales`,
`sale_items`, `payments`, `cash_sessions`, …), clients/fournisseurs, achats, finances,
`exchange_rates`, `conflict_records`, `sync_batches`, `sync_cursors`, `device_sync_states`,
`support_records`, extensions sectorielles. Elles suivront les mêmes conventions et chaque table
métier devra ajouter sa politique RLS dans sa migration.

## 7. Migrations

Voir [DATABASE_MIGRATIONS.md](DATABASE_MIGRATIONS.md).

## Phase 4 — synchronisation (migration `20261222000000_offline_sync`)
- `sales.occurred_at timestamptz NOT NULL DEFAULT now()` : instant réel de la vente (appareil, borné à l'arrivée) ; `created_at` = réception.
  Index `(tenant_id, occurred_at)`. Les ventes existantes reçoivent `occurred_at = created_at`.
- `sync_operations.result jsonb` : résultat mémorisé renvoyé tel quel au rejeu.
- Retour arrière : `prisma/rollbacks/20261222000000_offline_sync.down.sql` (testé par le test d'aller-retour de migrations).

## Phase 5 — clients, achats, finances (migration `20261223000000_customers_purchases_finance`)
Tables : `customers`, `customer_ledger_entries`, `financial_accounts`, `financial_transactions`, `supplier_ledger_entries`,
`purchases`, `purchase_items`, `purchase_payments`, `expense_categories`, `expenses` — `tenant_id`, RLS forcée, FK composites.
Ajout seul (triggers + privilèges) : les deux journaux, `financial_transactions`, `purchases`, `purchase_items`, `purchase_payments`.
`expenses` : seul le passage `recorded → voided` est permis (`expenses_guard`). `sales` gagne `customer_id` et `credit_amount` ;
`sales_amounts_chk` devient `credit_amount = max(total − encaissé, 0)` et `change_given = max(encaissé − total, 0)`,
`credit_amount > 0` exige un client. Signes imposés par CHECK (ex. `sale_credit > 0`, `payment < 0`). Voir ADR-008.
Retour arrière : `prisma/rollbacks/20261223000000_customers_purchases_finance.down.sql` (refuse s'il existe des ventes à crédit).

### Retours sur ventes à crédit (migration `20261224000000_credit_sale_returns`)
Aucune table : les contraintes `customer_ledger_type_chk`, `customer_ledger_sign_chk` et `customer_ledger_sale_chk` acceptent le
type `return_credit` (montant négatif, lié à la vente). Retour arrière : `prisma/rollbacks/20261224000000_credit_sale_returns.down.sql`
(refuse s'il existe des lignes `return_credit`).

## Phase 8 — extensions sectorielles (migration `20270101000000_sector_extensions`)
Boutique : `variant_options`. Supermarché : `aisles`, `aisle_products`, `scale_formats`, `variant_plus`. Pharmacie : `product_lots`,
`lot_balances`, `lot_movements` (ajout seul). Restaurant : `dining_tables`, `restaurant_orders`, `restaurant_order_items`,
`kitchen_tickets`, `restaurant_bills`. Quincaillerie et grossiste : `variant_units`, `price_tiers`. Toutes portent
`tenant_id`, RLS forcée et FK composites ; isolation testée par `sector-isolation.db-spec.ts`. Invariant : pour un article suivi,
la somme des lots égale `inventories.quantity`. Retour arrière : `prisma/rollbacks/20270101000000_sector_extensions.down.sql`.

## Phase 9 — restauration et reprise (migration `20270102000000_restore_recovery`)
`system_state` : une seule ligne, globale (sans `tenant_id` : aucune donnée d'entreprise), lecture seule pour `toppos_app` ; `data_epoch`
change après chaque restauration. `sync_operations.original_user_id` : auteur d'une vente envoyée par un responsable (FK composite vers
`users`). Retour arrière : `prisma/rollbacks/20270102000000_restore_recovery.down.sql`.
