-- Retour arrière : refuse si des retours sur ventes à crédit existent (les écritures ne peuvent pas être perdues).
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "customer_ledger_entries" WHERE "type" = 'return_credit') THEN
    RAISE EXCEPTION 'Retour arrière refusé : des retours sur ventes à crédit existent';
  END IF;
END $$;
ALTER TABLE "customer_ledger_entries"
  DROP CONSTRAINT "customer_ledger_type_chk",
  DROP CONSTRAINT "customer_ledger_sign_chk",
  DROP CONSTRAINT "customer_ledger_sale_chk";
ALTER TABLE "customer_ledger_entries"
  ADD CONSTRAINT "customer_ledger_type_chk" CHECK ("type" IN ('sale_credit', 'payment', 'void_credit', 'adjustment')),
  ADD CONSTRAINT "customer_ledger_sign_chk" CHECK (
    ("type" = 'sale_credit' AND "amount" > 0) OR ("type" IN ('payment', 'void_credit') AND "amount" < 0) OR ("type" = 'adjustment' AND "amount" <> 0)
  ),
  ADD CONSTRAINT "customer_ledger_sale_chk" CHECK (("type" IN ('sale_credit', 'void_credit')) = ("sale_id" IS NOT NULL));
