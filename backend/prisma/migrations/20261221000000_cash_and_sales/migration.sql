-- Phase 3 : caisse et ventes (sessions de caisse, ventes, paiements, retours).
-- Prix hors taxe ; montants numeric(18,4) dans la devise de base ; arrondi défini à 2 décimales (voir ADR-006).

-- CreateEnum
CREATE TYPE "payment_kind" AS ENUM ('cash', 'card', 'mobile', 'transfer', 'other');

-- CreateEnum
CREATE TYPE "cash_session_status" AS ENUM ('open', 'closed');

-- CreateEnum
CREATE TYPE "cash_movement_type" AS ENUM ('sale', 'refund', 'deposit', 'withdrawal', 'expense');

-- CreateEnum
CREATE TYPE "sale_status" AS ENUM ('completed', 'voided');

-- AlterTable
ALTER TABLE "products" ADD COLUMN     "tax_rate" DECIMAL(7,4) NOT NULL DEFAULT 0;

-- CreateTable
CREATE TABLE "payment_methods" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "code" VARCHAR(32) NOT NULL,
    "name" VARCHAR(80) NOT NULL,
    "kind" "payment_kind" NOT NULL,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "version" INTEGER NOT NULL DEFAULT 1,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "payment_methods_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "cash_sessions" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "cashier_user_id" UUID NOT NULL,
    "opening_float" DECIMAL(18,4) NOT NULL,
    "status" "cash_session_status" NOT NULL DEFAULT 'open',
    "opened_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "closed_at" TIMESTAMPTZ(6),
    "closed_by" UUID,
    "counted_cash" DECIMAL(18,4),
    "expected_cash" DECIMAL(18,4),
    "difference" DECIMAL(18,4),
    "note" VARCHAR(300),

    CONSTRAINT "cash_sessions_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "cash_movements" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "session_id" UUID NOT NULL,
    "type" "cash_movement_type" NOT NULL,
    "amount" DECIMAL(18,4) NOT NULL,
    "sale_id" UUID,
    "return_id" UUID,
    "reason" VARCHAR(300),
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "cash_movements_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "sales" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "session_id" UUID NOT NULL,
    "cashier_user_id" UUID NOT NULL,
    "number" VARCHAR(40) NOT NULL,
    "status" "sale_status" NOT NULL DEFAULT 'completed',
    "currency" CHAR(3) NOT NULL,
    "exchange_rate" DECIMAL(18,8) NOT NULL DEFAULT 1,
    "subtotal" DECIMAL(18,4) NOT NULL,
    "discount_total" DECIMAL(18,4) NOT NULL,
    "tax_total" DECIMAL(18,4) NOT NULL,
    "total" DECIMAL(18,4) NOT NULL,
    "tendered" DECIMAL(18,4) NOT NULL,
    "change_given" DECIMAL(18,4) NOT NULL,
    "note" VARCHAR(300),
    "idempotency_key" VARCHAR(128) NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "voided_at" TIMESTAMPTZ(6),
    "voided_by" UUID,
    "void_reason" VARCHAR(300),

    CONSTRAINT "sales_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "sale_lines" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "sale_id" UUID NOT NULL,
    "position" INTEGER NOT NULL DEFAULT 0,
    "variant_id" UUID NOT NULL,
    "product_name" VARCHAR(200) NOT NULL,
    "variant_name" VARCHAR(200) NOT NULL,
    "sku" VARCHAR(64) NOT NULL,
    "track_stock" BOOLEAN NOT NULL,
    "quantity" DECIMAL(18,3) NOT NULL,
    "unit_price" DECIMAL(18,4) NOT NULL,
    "cost_price" DECIMAL(18,4) NOT NULL,
    "discount_amount" DECIMAL(18,4) NOT NULL,
    "tax_rate" DECIMAL(7,4) NOT NULL,
    "net_amount" DECIMAL(18,4) NOT NULL,
    "tax_amount" DECIMAL(18,4) NOT NULL,
    "line_total" DECIMAL(18,4) NOT NULL,

    CONSTRAINT "sale_lines_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "sale_payments" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "sale_id" UUID NOT NULL,
    "method_id" UUID NOT NULL,
    "method_code" VARCHAR(32) NOT NULL,
    "method_kind" "payment_kind" NOT NULL,
    "amount" DECIMAL(18,4) NOT NULL,
    "entry" VARCHAR(16) NOT NULL DEFAULT 'manual',
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "sale_payments_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "sale_returns" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "sale_id" UUID NOT NULL,
    "number" VARCHAR(40) NOT NULL,
    "reason" VARCHAR(300) NOT NULL,
    "refund_total" DECIMAL(18,4) NOT NULL,
    "refund_method_id" UUID NOT NULL,
    "session_id" UUID,
    "created_by" UUID NOT NULL,
    "idempotency_key" VARCHAR(128) NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "sale_returns_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "sale_return_lines" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "return_id" UUID NOT NULL,
    "sale_line_id" UUID NOT NULL,
    "quantity" DECIMAL(18,3) NOT NULL,
    "amount" DECIMAL(18,4) NOT NULL,

    CONSTRAINT "sale_return_lines_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "document_sequences" (
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "kind" VARCHAR(16) NOT NULL,
    "last_value" INTEGER NOT NULL DEFAULT 0,

    CONSTRAINT "document_sequences_pkey" PRIMARY KEY ("tenant_id","branch_id","kind")
);

-- CreateIndex
CREATE UNIQUE INDEX "payment_methods_tenant_id_id_key" ON "payment_methods"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "payment_methods_tenant_id_code_key" ON "payment_methods"("tenant_id", "code");

-- CreateIndex
CREATE INDEX "cash_sessions_tenant_id_branch_id_status_idx" ON "cash_sessions"("tenant_id", "branch_id", "status");

-- CreateIndex
CREATE UNIQUE INDEX "cash_sessions_tenant_id_id_key" ON "cash_sessions"("tenant_id", "id");

-- CreateIndex
CREATE INDEX "cash_movements_tenant_id_session_id_idx" ON "cash_movements"("tenant_id", "session_id");

-- CreateIndex
CREATE INDEX "sales_tenant_id_branch_id_created_at_idx" ON "sales"("tenant_id", "branch_id", "created_at" DESC);

-- CreateIndex
CREATE INDEX "sales_tenant_id_session_id_idx" ON "sales"("tenant_id", "session_id");

-- CreateIndex
CREATE UNIQUE INDEX "sales_tenant_id_id_key" ON "sales"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "sales_tenant_id_number_key" ON "sales"("tenant_id", "number");

-- CreateIndex
CREATE UNIQUE INDEX "sales_tenant_id_idempotency_key_key" ON "sales"("tenant_id", "idempotency_key");

-- CreateIndex
CREATE INDEX "sale_lines_tenant_id_sale_id_idx" ON "sale_lines"("tenant_id", "sale_id");

-- CreateIndex
CREATE UNIQUE INDEX "sale_lines_tenant_id_id_key" ON "sale_lines"("tenant_id", "id");

-- CreateIndex
CREATE INDEX "sale_payments_tenant_id_sale_id_idx" ON "sale_payments"("tenant_id", "sale_id");

-- CreateIndex
CREATE INDEX "sale_returns_tenant_id_sale_id_idx" ON "sale_returns"("tenant_id", "sale_id");

-- CreateIndex
CREATE UNIQUE INDEX "sale_returns_tenant_id_id_key" ON "sale_returns"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "sale_returns_tenant_id_number_key" ON "sale_returns"("tenant_id", "number");

-- CreateIndex
CREATE UNIQUE INDEX "sale_returns_tenant_id_idempotency_key_key" ON "sale_returns"("tenant_id", "idempotency_key");

-- CreateIndex
CREATE INDEX "sale_return_lines_tenant_id_return_id_idx" ON "sale_return_lines"("tenant_id", "return_id");

-- CreateIndex
CREATE INDEX "sale_return_lines_tenant_id_sale_line_id_idx" ON "sale_return_lines"("tenant_id", "sale_line_id");

-- AddForeignKey
ALTER TABLE "payment_methods" ADD CONSTRAINT "payment_methods_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "cash_sessions" ADD CONSTRAINT "cash_sessions_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "cash_sessions" ADD CONSTRAINT "cash_sessions_tenant_id_branch_id_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "cash_movements" ADD CONSTRAINT "cash_movements_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "cash_movements" ADD CONSTRAINT "cash_movements_tenant_id_session_id_fkey" FOREIGN KEY ("tenant_id", "session_id") REFERENCES "cash_sessions"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sales" ADD CONSTRAINT "sales_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sales" ADD CONSTRAINT "sales_tenant_id_branch_id_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sales" ADD CONSTRAINT "sales_tenant_id_session_id_fkey" FOREIGN KEY ("tenant_id", "session_id") REFERENCES "cash_sessions"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_lines" ADD CONSTRAINT "sale_lines_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_lines" ADD CONSTRAINT "sale_lines_tenant_id_sale_id_fkey" FOREIGN KEY ("tenant_id", "sale_id") REFERENCES "sales"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_lines" ADD CONSTRAINT "sale_lines_tenant_id_variant_id_fkey" FOREIGN KEY ("tenant_id", "variant_id") REFERENCES "product_variants"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_payments" ADD CONSTRAINT "sale_payments_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_payments" ADD CONSTRAINT "sale_payments_tenant_id_sale_id_fkey" FOREIGN KEY ("tenant_id", "sale_id") REFERENCES "sales"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_payments" ADD CONSTRAINT "sale_payments_tenant_id_method_id_fkey" FOREIGN KEY ("tenant_id", "method_id") REFERENCES "payment_methods"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_returns" ADD CONSTRAINT "sale_returns_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_returns" ADD CONSTRAINT "sale_returns_tenant_id_sale_id_fkey" FOREIGN KEY ("tenant_id", "sale_id") REFERENCES "sales"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_returns" ADD CONSTRAINT "sale_returns_tenant_id_refund_method_id_fkey" FOREIGN KEY ("tenant_id", "refund_method_id") REFERENCES "payment_methods"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_return_lines" ADD CONSTRAINT "sale_return_lines_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_return_lines" ADD CONSTRAINT "sale_return_lines_tenant_id_return_id_fkey" FOREIGN KEY ("tenant_id", "return_id") REFERENCES "sale_returns"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "sale_return_lines" ADD CONSTRAINT "sale_return_lines_tenant_id_sale_line_id_fkey" FOREIGN KEY ("tenant_id", "sale_line_id") REFERENCES "sale_lines"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "document_sequences" ADD CONSTRAINT "document_sequences_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "document_sequences" ADD CONSTRAINT "document_sequences_tenant_id_branch_id_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;


-- ── Contraintes métier ──────────────────────────────────────────────────────
ALTER TABLE "products" ADD CONSTRAINT "products_tax_rate_chk" CHECK ("tax_rate" >= 0 AND "tax_rate" <= 100);
ALTER TABLE "payment_methods"
  ADD CONSTRAINT "payment_methods_code_chk" CHECK (length(btrim("code")) > 0),
  ADD CONSTRAINT "payment_methods_name_chk" CHECK (length(btrim("name")) > 0);
ALTER TABLE "cash_sessions"
  ADD CONSTRAINT "cash_sessions_float_chk" CHECK ("opening_float" >= 0),
  ADD CONSTRAINT "cash_sessions_closed_chk" CHECK (("status" = 'closed') = ("closed_at" IS NOT NULL));
-- Un caissier n'a qu'une session ouverte par succursale.
CREATE UNIQUE INDEX "cash_sessions_one_open_per_cashier" ON "cash_sessions"("tenant_id", "branch_id", "cashier_user_id") WHERE "status" = 'open';
ALTER TABLE "cash_movements"
  ADD CONSTRAINT "cash_movements_sign_chk" CHECK (
    ("type" IN ('sale', 'deposit') AND "amount" > 0) OR ("type" IN ('refund', 'withdrawal', 'expense') AND "amount" < 0)
  );
ALTER TABLE "sales"
  ADD CONSTRAINT "sales_amounts_chk" CHECK (
    "subtotal" >= 0 AND "discount_total" >= 0 AND "tax_total" >= 0 AND "total" >= 0
    AND "total" = "subtotal" - "discount_total" + "tax_total"
    AND "tendered" >= "total" AND "change_given" = "tendered" - "total"
  ),
  ADD CONSTRAINT "sales_rate_chk" CHECK ("exchange_rate" > 0),
  ADD CONSTRAINT "sales_currency_chk" CHECK ("currency" ~ '^[A-Z]{3}$'),
  ADD CONSTRAINT "sales_void_chk" CHECK (("status" = 'voided') = ("voided_at" IS NOT NULL)),
  ADD CONSTRAINT "sales_key_chk" CHECK (length("idempotency_key") >= 8);
ALTER TABLE "sale_lines"
  ADD CONSTRAINT "sale_lines_qty_chk" CHECK ("quantity" > 0),
  ADD CONSTRAINT "sale_lines_amounts_chk" CHECK (
    "unit_price" >= 0 AND "cost_price" >= 0 AND "discount_amount" >= 0 AND "net_amount" >= 0 AND "tax_amount" >= 0
    AND "line_total" = "net_amount" + "tax_amount"
  ),
  ADD CONSTRAINT "sale_lines_tax_rate_chk" CHECK ("tax_rate" >= 0 AND "tax_rate" <= 100);
ALTER TABLE "sale_payments" ADD CONSTRAINT "sale_payments_amount_chk" CHECK ("amount" > 0);
ALTER TABLE "sale_returns"
  ADD CONSTRAINT "sale_returns_total_chk" CHECK ("refund_total" > 0),
  ADD CONSTRAINT "sale_returns_key_chk" CHECK (length("idempotency_key") >= 8);
ALTER TABLE "sale_return_lines"
  ADD CONSTRAINT "sale_return_lines_chk" CHECK ("quantity" > 0 AND "amount" >= 0);
ALTER TABLE "document_sequences" ADD CONSTRAINT "document_sequences_chk" CHECK ("last_value" >= 0);

-- ── Immuabilité ─────────────────────────────────────────────────────────────
-- Journaux et pièces de vente : ajout seul.
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['cash_movements', 'sale_lines', 'sale_payments', 'sale_returns', 'sale_return_lines'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION "forbid_mutation"()', t || '_append_only_row', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE TRUNCATE ON %I FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"()', t || '_append_only_truncate', t);
  END LOOP;
END $$;

-- Une vente n'est jamais supprimée ; seule l'annulation (statut et motif) peut la modifier, une seule fois.
CREATE FUNCTION "sales_guard"() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF OLD."status" = 'voided' THEN
      RAISE EXCEPTION 'Une vente annulée est figée' USING ERRCODE = 'restrict_violation';
    END IF;
    IF (to_jsonb(NEW) - 'status' - 'voided_at' - 'voided_by' - 'void_reason')
       IS DISTINCT FROM (to_jsonb(OLD) - 'status' - 'voided_at' - 'voided_by' - 'void_reason') THEN
      RAISE EXCEPTION 'Une vente validée est immuable (seule l''annulation est permise)' USING ERRCODE = 'restrict_violation';
    END IF;
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'Les ventes ne sont jamais supprimées : % interdit', TG_OP USING ERRCODE = 'restrict_violation';
END;
$$;
CREATE TRIGGER "sales_guard_row" BEFORE UPDATE OR DELETE ON "sales" FOR EACH ROW EXECUTE FUNCTION "sales_guard"();
CREATE TRIGGER "sales_guard_truncate" BEFORE TRUNCATE ON "sales" FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"();

-- ── Row-Level Security ──────────────────────────────────────────────────────
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'payment_methods', 'cash_sessions', 'cash_movements', 'sales', 'sale_lines', 'sale_payments',
    'sale_returns', 'sale_return_lines', 'document_sequences'
  ] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format(
      'CREATE POLICY "tenant_isolation" ON %I USING ("tenant_id" = "app_current_tenant_id"()) WITH CHECK ("tenant_id" = "app_current_tenant_id"())',
      t
    );
  END LOOP;
END $$;

-- ── Permission « sales.discount » (donnée de référence, identique à src/access/catalog.ts) ──
INSERT INTO "permissions" ("code", "description") VALUES ('sales.discount', 'Accorder des remises sur les ventes')
ON CONFLICT ("code") DO NOTHING;

-- ── Privilèges ──────────────────────────────────────────────────────────────
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app') THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON "payment_methods", "cash_sessions", "document_sequences" TO toppos_app;
    GRANT SELECT, INSERT, UPDATE ON "sales" TO toppos_app;
    GRANT SELECT, INSERT ON "cash_movements", "sale_lines", "sale_payments", "sale_returns", "sale_return_lines" TO toppos_app;
    REVOKE UPDATE, DELETE, TRUNCATE ON "cash_movements", "sale_lines", "sale_payments", "sale_returns", "sale_return_lines" FROM toppos_app;
    REVOKE DELETE, TRUNCATE ON "sales" FROM toppos_app;
  END IF;
END $$;
