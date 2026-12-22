-- Multi-devises (décaissements) : règlements fournisseurs et dépenses en devise étrangère. Voir ADR-014.
-- `amount` reste la contre-valeur en devise de base ; devise, montant d'origine et taux sont figés.
ALTER TABLE "purchase_payments"
  ADD COLUMN "currency" CHAR(3),
  ADD COLUMN "foreign_amount" DECIMAL(18,4),
  ADD COLUMN "exchange_rate" DECIMAL(18,8);
ALTER TABLE "purchase_payments"
  ADD CONSTRAINT "purchase_payments_foreign_chk" CHECK (
    ("currency" IS NULL AND "foreign_amount" IS NULL AND "exchange_rate" IS NULL)
    OR ("currency" ~ '^[A-Z]{3}$' AND "foreign_amount" > 0 AND "exchange_rate" > 0)
  );
ALTER TABLE "expenses"
  ADD COLUMN "currency" CHAR(3),
  ADD COLUMN "foreign_amount" DECIMAL(18,4),
  ADD COLUMN "exchange_rate" DECIMAL(18,8);
ALTER TABLE "expenses"
  ADD CONSTRAINT "expenses_foreign_chk" CHECK (
    ("currency" IS NULL AND "foreign_amount" IS NULL AND "exchange_rate" IS NULL)
    OR ("currency" ~ '^[A-Z]{3}$' AND "foreign_amount" > 0 AND "exchange_rate" > 0)
  );
