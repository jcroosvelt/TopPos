-- Multi-devises (encaissements) : taux de change historisés + devise/taux enregistrés sur chaque paiement. Voir ADR-014.
CREATE TABLE "exchange_rates" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "currency" CHAR(3) NOT NULL,
    "rate" DECIMAL(18,8) NOT NULL,
    "note" VARCHAR(300),
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "exchange_rates_pkey" PRIMARY KEY ("id")
);
CREATE INDEX "exchange_rates_tenant_id_currency_created_at_idx" ON "exchange_rates"("tenant_id", "currency", "created_at" DESC);
ALTER TABLE "exchange_rates" ADD CONSTRAINT "exchange_rates_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "exchange_rates"
  ADD CONSTRAINT "exchange_rates_currency_chk" CHECK ("currency" ~ '^[A-Z]{3}$'),
  ADD CONSTRAINT "exchange_rates_rate_chk" CHECK ("rate" > 0);
CREATE TRIGGER "exchange_rates_append_only_row" BEFORE UPDATE OR DELETE ON "exchange_rates" FOR EACH ROW EXECUTE FUNCTION "forbid_mutation"();
CREATE TRIGGER "exchange_rates_append_only_truncate" BEFORE TRUNCATE ON "exchange_rates" FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"();
ALTER TABLE "exchange_rates" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "exchange_rates" FORCE ROW LEVEL SECURITY;
CREATE POLICY "tenant_isolation" ON "exchange_rates" USING ("tenant_id" = "app_current_tenant_id"()) WITH CHECK ("tenant_id" = "app_current_tenant_id"());

-- Paiement en devise étrangère : montant d'origine, devise et taux figés ; `amount` reste la contre-valeur en devise de base.
ALTER TABLE "sale_payments"
  ADD COLUMN "currency" CHAR(3),
  ADD COLUMN "foreign_amount" DECIMAL(18,4),
  ADD COLUMN "exchange_rate" DECIMAL(18,8);
ALTER TABLE "sale_payments"
  ADD CONSTRAINT "sale_payments_foreign_chk" CHECK (
    ("currency" IS NULL AND "foreign_amount" IS NULL AND "exchange_rate" IS NULL)
    OR ("currency" ~ '^[A-Z]{3}$' AND "foreign_amount" > 0 AND "exchange_rate" > 0)
  );

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app') THEN
    GRANT SELECT, INSERT ON "exchange_rates" TO toppos_app;
    REVOKE UPDATE, DELETE, TRUNCATE ON "exchange_rates" FROM toppos_app;
  END IF;
END $$;
