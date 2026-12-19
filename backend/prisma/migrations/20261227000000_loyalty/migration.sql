-- Programme de fidélité : un programme par entreprise, journal de points en ajout seul. Voir ADR-013.
CREATE TABLE "loyalty_programs" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "enabled" BOOLEAN NOT NULL DEFAULT false,
    "spend_per_point" DECIMAL(18,4) NOT NULL,
    "point_value" DECIMAL(18,4) NOT NULL,
    "version" INTEGER NOT NULL DEFAULT 1,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "loyalty_programs_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "loyalty_programs_tenant_id_key" ON "loyalty_programs"("tenant_id");
ALTER TABLE "loyalty_programs" ADD CONSTRAINT "loyalty_programs_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "loyalty_programs"
  ADD CONSTRAINT "loyalty_programs_chk" CHECK ("spend_per_point" > 0 AND "point_value" > 0);

CREATE TABLE "loyalty_entries" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "customer_id" UUID NOT NULL,
    "type" VARCHAR(16) NOT NULL,
    "points" INTEGER NOT NULL,
    "sale_id" UUID,
    "note" VARCHAR(300),
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "loyalty_entries_pkey" PRIMARY KEY ("id")
);
CREATE INDEX "loyalty_entries_tenant_id_customer_id_created_at_idx" ON "loyalty_entries"("tenant_id", "customer_id", "created_at" DESC);
CREATE INDEX "loyalty_entries_tenant_id_sale_id_idx" ON "loyalty_entries"("tenant_id", "sale_id");
-- Une seule écriture de chaque type « unique » par vente (gains, utilisation, leurs annulations).
CREATE UNIQUE INDEX "loyalty_entries_once_per_sale" ON "loyalty_entries"("tenant_id", "sale_id", "type")
  WHERE "type" IN ('earn', 'redeem', 'earn_void', 'redeem_void');
ALTER TABLE "loyalty_entries" ADD CONSTRAINT "loyalty_entries_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "loyalty_entries" ADD CONSTRAINT "loyalty_entries_customer_fkey" FOREIGN KEY ("tenant_id", "customer_id") REFERENCES "customers"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "loyalty_entries" ADD CONSTRAINT "loyalty_entries_sale_fkey" FOREIGN KEY ("tenant_id", "sale_id") REFERENCES "sales"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "loyalty_entries"
  ADD CONSTRAINT "loyalty_entries_type_chk" CHECK ("type" IN ('earn', 'redeem', 'earn_void', 'redeem_void', 'earn_return', 'redeem_refund', 'adjustment')),
  ADD CONSTRAINT "loyalty_entries_sign_chk" CHECK (
    ("type" IN ('earn', 'redeem_void', 'redeem_refund') AND "points" > 0)
    OR ("type" IN ('redeem', 'earn_void', 'earn_return') AND "points" < 0)
    OR ("type" = 'adjustment' AND "points" <> 0)
  ),
  ADD CONSTRAINT "loyalty_entries_sale_chk" CHECK (("type" = 'adjustment') = ("sale_id" IS NULL));

CREATE TRIGGER "loyalty_entries_append_only_row" BEFORE UPDATE OR DELETE ON "loyalty_entries" FOR EACH ROW EXECUTE FUNCTION "forbid_mutation"();
CREATE TRIGGER "loyalty_entries_append_only_truncate" BEFORE TRUNCATE ON "loyalty_entries" FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"();
CREATE TRIGGER "loyalty_programs_no_delete" BEFORE DELETE ON "loyalty_programs" FOR EACH ROW EXECUTE FUNCTION "forbid_mutation"();
CREATE TRIGGER "loyalty_programs_no_truncate" BEFORE TRUNCATE ON "loyalty_programs" FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"();

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['loyalty_programs', 'loyalty_entries'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format(
      'CREATE POLICY "tenant_isolation" ON %I USING ("tenant_id" = "app_current_tenant_id"()) WITH CHECK ("tenant_id" = "app_current_tenant_id"())',
      t
    );
  END LOOP;
END $$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app') THEN
    GRANT SELECT, INSERT, UPDATE ON "loyalty_programs" TO toppos_app;
    REVOKE DELETE, TRUNCATE ON "loyalty_programs" FROM toppos_app;
    GRANT SELECT, INSERT ON "loyalty_entries" TO toppos_app;
    REVOKE UPDATE, DELETE, TRUNCATE ON "loyalty_entries" FROM toppos_app;
  END IF;
END $$;
