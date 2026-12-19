-- Retour arrière : refuse s'il existe des écritures créées par cette migration (elles ne peuvent pas être perdues).
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "purchase_returns")
     OR EXISTS (SELECT 1 FROM "account_transfers")
     OR EXISTS (SELECT 1 FROM "stock_transfers")
     OR EXISTS (SELECT 1 FROM "purchase_orders") THEN
    RAISE EXCEPTION 'Retour arrière refusé : retours fournisseur, virements, transferts ou bons de commande existent';
  END IF;
END $$;
DROP TABLE "purchase_order_items", "purchase_orders", "stock_transfer_items", "stock_transfers",
  "account_transfers", "purchase_return_items", "purchase_returns";
DROP FUNCTION "purchase_orders_guard"();
ALTER TABLE "stock_movements" DROP CONSTRAINT "stock_movements_sign_chk";
ALTER TABLE "stock_movements"
  ADD CONSTRAINT "stock_movements_sign_chk" CHECK (
    ("type" IN ('initial', 'receipt') AND "quantity_delta" > 0)
    OR ("type" IN ('issue', 'loss', 'damage') AND "quantity_delta" < 0)
    OR "type" IN ('adjustment', 'count_correction')
  );
ALTER TABLE "financial_transactions"
  DROP CONSTRAINT "financial_transactions_kind_chk",
  DROP CONSTRAINT "financial_transactions_sign_chk";
ALTER TABLE "financial_transactions"
  ADD CONSTRAINT "financial_transactions_kind_chk" CHECK ("kind" IN ('supplier_payment', 'customer_payment', 'expense', 'expense_void', 'adjustment')),
  ADD CONSTRAINT "financial_transactions_sign_chk" CHECK (
    ("kind" IN ('customer_payment', 'expense_void') AND "amount" > 0) OR ("kind" IN ('supplier_payment', 'expense') AND "amount" < 0) OR ("kind" = 'adjustment' AND "amount" <> 0)
  );
ALTER TABLE "supplier_ledger_entries"
  DROP CONSTRAINT "supplier_ledger_type_chk",
  DROP CONSTRAINT "supplier_ledger_sign_chk";
ALTER TABLE "supplier_ledger_entries"
  ADD CONSTRAINT "supplier_ledger_type_chk" CHECK ("type" IN ('purchase', 'payment', 'adjustment')),
  ADD CONSTRAINT "supplier_ledger_sign_chk" CHECK (
    ("type" = 'purchase' AND "amount" > 0) OR ("type" = 'payment' AND "amount" < 0) OR ("type" = 'adjustment' AND "amount" <> 0)
  );
