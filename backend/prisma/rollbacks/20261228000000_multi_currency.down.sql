-- Retour arrière : refuse s'il existe des taux ou des paiements en devise étrangère.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "exchange_rates") OR EXISTS (SELECT 1 FROM "sale_payments" WHERE "currency" IS NOT NULL) THEN
    RAISE EXCEPTION 'Retour arrière refusé : des taux de change ou des paiements en devise étrangère existent';
  END IF;
END $$;
ALTER TABLE "sale_payments" DROP CONSTRAINT "sale_payments_foreign_chk";
ALTER TABLE "sale_payments" DROP COLUMN "currency", DROP COLUMN "foreign_amount", DROP COLUMN "exchange_rate";
DROP TABLE "exchange_rates";
