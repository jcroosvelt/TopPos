# ADR-003 — Synchronisation hors connexion (amorce)

- **Statut :** Acceptée — finalisée en Phase 4 (voir ADR-007, docs/OFFLINE_FIRST.md et docs/SYNC_PROTOCOL.md)
- **Date :** 2026-12-17

## Décisions déjà actées (reflétées dans le schéma Phase 0)
1. Chaque opération locale porte une **clé d'idempotence** générée sur l'appareil ; le serveur la
   rend unique par tenant (`UNIQUE (tenant_id, idempotency_key)`). Une répétition ne peut pas créer
   un second effet, **garanti par la base**, pas seulement par le code.
2. Statuts d'opération : `pending`, `in_progress`, `synced`, `failed`, `needs_review`.
3. Une opération locale n'est jamais supprimée avant confirmation durable du serveur.
4. Les ventes validées sont immuables ; les corrections passent par retours/écritures correctives.
5. Le statut réseau et le statut de synchronisation sont deux notions distinctes dans l'interface.

## Décidé en Phase 4
Moteur de stockage : sembast (IndexedDB sur le Web) — ADR-007. Format des lots et du curseur : `docs/SYNC_PROTOCOL.md`.
Conflits de stock : jamais résolus en silence (`needs_review`, rejeu explicite). Tolérance de licence hors ligne :
reportée avec le module de licences. Chiffrement des données locales : reporté (Phase 9), risque documenté dans l'ADR-007.
