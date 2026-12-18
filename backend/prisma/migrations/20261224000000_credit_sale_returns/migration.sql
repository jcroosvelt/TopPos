-- Phase 5 (complément) : retours sur ventes à crédit.
-- Un retour réduit d'abord la créance du client (écriture `return_credit`, négative, liée à la vente) ;
-- seul le reste est remboursé.
ALTER TABLE "customer_ledger_entries"
  DROP CONSTRAINT "customer_ledger_type_chk",
  DROP CONSTRAINT "customer_ledger_sign_chk",
  DROP CONSTRAINT "customer_ledger_sale_chk";
ALTER TABLE "customer_ledger_entries"
  ADD CONSTRAINT "customer_ledger_type_chk" CHECK (
    "type" IN ('sale_credit', 'payment', 'void_credit', 'adjustment', 'return_credit')
  ),
  ADD CONSTRAINT "customer_ledger_sign_chk" CHECK (
    ("type" = 'sale_credit' AND "amount" > 0)
    OR ("type" IN ('payment', 'void_credit', 'return_credit') AND "amount" < 0)
    OR ("type" = 'adjustment' AND "amount" <> 0)
  ),
  ADD CONSTRAINT "customer_ledger_sale_chk" CHECK (
    ("type" IN ('sale_credit', 'void_credit', 'return_credit')) = ("sale_id" IS NOT NULL)
  );
