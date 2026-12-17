# ADR-003 — Synchronisation hors connexion (amorce)

- **Statut :** Proposée — sera finalisée en Phase 4
- **Date :** 2026-12-17

## Décisions déjà actées (reflétées dans le schéma Phase 0)
1. Chaque opération locale porte une **clé d'idempotence** générée sur l'appareil ; le serveur la
   rend unique par tenant (`UNIQUE (tenant_id, idempotency_key)`). Une répétition ne peut pas créer
   un second effet, **garanti par la base**, pas seulement par le code.
2. Statuts d'opération : `pending`, `in_progress`, `synced`, `failed`, `needs_review`.
3. Une opération locale n'est jamais supprimée avant confirmation durable du serveur.
4. Les ventes validées sont immuables ; les corrections passent par retours/écritures correctives.
5. Le statut réseau et le statut de synchronisation sont deux notions distinctes dans l'interface.

## À décider en Phase 4
Moteur de stockage Web (IndexedDB vs alternative Drift Web), format des lots et du curseur,
politique de résolution des conflits de stock entre appareils déconnectés, tolérance hors ligne
de la licence, chiffrement des données locales.
