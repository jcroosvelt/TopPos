-- Retour arrière : refuse s'il existe des règlements ou dépenses en devise étrangère.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "purchase_payments" WHERE "currency" IS NOT NULL)
     OR EXISTS (SELECT 1 FROM "expenses" WHERE "currency" IS NOT NULL) THEN
    RAISE EXCEPTION 'Retour arrière refusé : des règlements ou dépenses en devise étrangère existent';
  END IF;
END $$;
ALTER TABLE "purchase_payments" DROP CONSTRAINT "purchase_payments_foreign_chk";
ALTER TABLE "purchase_payments" DROP COLUMN "currency", DROP COLUMN "foreign_amount", DROP COLUMN "exchange_rate";
ALTER TABLE "expenses" DROP CONSTRAINT "expenses_foreign_chk";
ALTER TABLE "expenses" DROP COLUMN "currency", DROP COLUMN "foreign_amount", DROP COLUMN "exchange_rate";
