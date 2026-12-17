# Référence API — Phase 1

Préfixe : `/api/v1`. Authentification : `Authorization: Bearer <jeton d'accès>`. Le tenant provient du
jeton, **jamais** du corps ni de l'URL. Les champs inconnus du corps sont refusés (400). Erreurs :
`{ "error": { "code", "message", "statusCode", "requestId" } }`.

| Méthode | Route | Permission | Remarque |
| --- | --- | --- | --- |
| POST | `/auth/login` | public | `{tenant, email, password, device?}` → jetons + profil ; 10/min |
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
| GET | `/audit-logs` | `audit.view` | filtres `action`, `entityType`, `entityId` |
| GET | `/health`, `/health/ready` | public | |

Codes d'erreur métier : `invalid_credentials`, `account_locked` (429), `device_revoked`,
`password_change_required` (403), `invalid_current_password`, `weak_password`, `invalid_refresh_token`,
`privilege_escalation`, `role_immutable`, `role_in_use`, `role_exists`, `email_taken`,
`branch_code_taken`, `version_conflict`.

## Permissions (catalogue, 21)
`sales.view/create/refund/cancel`, `products.view/create/edit/edit_price`, `inventory.view/adjust`,
`purchases.manage`, `expenses.manage`, `customers.manage`, `cash.manage`, `reports.view`,
`users.manage`, `roles.manage`, `branches.manage`, `devices.manage`, `settings.manage`, `audit.view`.
Rôles système créés par entreprise : owner, admin, manager, cashier, storekeeper, accountant, waiter
(définis dans `backend/src/access/catalog.ts`, identiques à la migration — vérifié par test).
