-- Retour arrière de la Phase 3 (destructif : supprime ventes, caisses et retours).
DELETE FROM "permissions" WHERE "code" = 'sales.discount';
DROP TABLE IF EXISTS "sale_return_lines", "sale_returns", "sale_payments", "sale_lines", "cash_movements", "sales", "cash_sessions", "payment_methods", "document_sequences" CASCADE;
DROP FUNCTION IF EXISTS "sales_guard"();
ALTER TABLE "products" DROP COLUMN IF EXISTS "tax_rate";
DROP TYPE IF EXISTS "sale_status", "cash_movement_type", "cash_session_status", "payment_kind";
