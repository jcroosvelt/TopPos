-- Retour arrière de la Phase 5 (clients/crédit, achats, dépenses, trésorerie).
-- Refuse de s'exécuter si des ventes à crédit existent : supprimer la créance fausserait les comptes.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "sales" WHERE "credit_amount" > 0) THEN
    RAISE EXCEPTION 'Retour arrière refusé : des ventes à crédit existent (perte de créances)';
  END IF;
END $$;

ALTER TABLE "sales" DROP CONSTRAINT IF EXISTS "sales_credit_customer_chk";
ALTER TABLE "sales" DROP CONSTRAINT IF EXISTS "sales_amounts_chk";
ALTER TABLE "sales" ADD CONSTRAINT "sales_amounts_chk" CHECK (
  "subtotal" >= 0 AND "discount_total" >= 0 AND "tax_total" >= 0 AND "total" >= 0
  AND "total" = "subtotal" - "discount_total" + "tax_total"
  AND "tendered" >= "total" AND "change_given" = "tendered" - "total"
);
ALTER TABLE "sales" DROP CONSTRAINT IF EXISTS "sales_customer_fkey";
DROP INDEX IF EXISTS "sales_tenant_id_customer_id_idx";
ALTER TABLE "sales" DROP COLUMN IF EXISTS "customer_id";
ALTER TABLE "sales" DROP COLUMN IF EXISTS "credit_amount";

DROP TABLE IF EXISTS "expenses";
DROP FUNCTION IF EXISTS "expenses_guard"();
DROP TABLE IF EXISTS "expense_categories";
DROP TABLE IF EXISTS "purchase_payments";
DROP TABLE IF EXISTS "purchase_items";
DROP TABLE IF EXISTS "supplier_ledger_entries";
DROP TABLE IF EXISTS "purchases";
DROP TABLE IF EXISTS "customer_ledger_entries";
DROP TABLE IF EXISTS "financial_transactions";
DROP TABLE IF EXISTS "financial_accounts";
DROP TABLE IF EXISTS "customers";

DELETE FROM "role_permissions" WHERE "permission_id" IN (SELECT "id" FROM "permissions" WHERE "code" IN ('customers.view', 'sales.credit'));
DELETE FROM "permissions" WHERE "code" IN ('customers.view', 'sales.credit');
