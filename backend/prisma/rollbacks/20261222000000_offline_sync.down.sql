-- Retour arrière de la Phase 4 (perd la date réelle des ventes et les résultats d'opérations).
DROP INDEX IF EXISTS "sales_tenant_id_occurred_at_idx";
ALTER TABLE "sync_operations" DROP COLUMN IF EXISTS "result";
ALTER TABLE "sales" DROP COLUMN IF EXISTS "occurred_at";
