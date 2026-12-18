-- Phase 5 — Clients et crédit, achats et dettes fournisseurs, dépenses et comptes de trésorerie.

-- ── Clients ─────────────────────────────────────────────────────────────────
CREATE TABLE "customers" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "name" VARCHAR(200) NOT NULL,
    "phone" VARCHAR(40),
    "email" VARCHAR(254),
    "address" VARCHAR(300),
    "notes" VARCHAR(1000),
    "credit_limit" DECIMAL(18,4) NOT NULL DEFAULT 0,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "version" INTEGER NOT NULL DEFAULT 1,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "customers_pkey" PRIMARY KEY ("id")
);

-- Journal des créances : montant signé, positif = le client doit davantage. Solde = somme.
CREATE TABLE "customer_ledger_entries" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "customer_id" UUID NOT NULL,
    "type" VARCHAR(16) NOT NULL,
    "amount" DECIMAL(18,4) NOT NULL,
    "sale_id" UUID,
    "method_id" UUID,
    "account_id" UUID,
    "note" VARCHAR(300),
    "idempotency_key" VARCHAR(128),
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "customer_ledger_entries_pkey" PRIMARY KEY ("id")
);

-- ── Trésorerie ──────────────────────────────────────────────────────────────
CREATE TABLE "financial_accounts" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "name" VARCHAR(120) NOT NULL,
    "kind" VARCHAR(16) NOT NULL,
    "currency" CHAR(3) NOT NULL,
    "opening_balance" DECIMAL(18,4) NOT NULL DEFAULT 0,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "version" INTEGER NOT NULL DEFAULT 1,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "financial_accounts_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "financial_transactions" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "account_id" UUID NOT NULL,
    "kind" VARCHAR(24) NOT NULL,
    "amount" DECIMAL(18,4) NOT NULL,
    "ref_type" VARCHAR(24),
    "ref_id" UUID,
    "note" VARCHAR(300),
    "idempotency_key" VARCHAR(128),
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "financial_transactions_pkey" PRIMARY KEY ("id")
);

-- ── Achats et fournisseurs ──────────────────────────────────────────────────
CREATE TABLE "supplier_ledger_entries" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "supplier_id" UUID NOT NULL,
    "type" VARCHAR(16) NOT NULL,
    "amount" DECIMAL(18,4) NOT NULL,
    "purchase_id" UUID,
    "account_id" UUID,
    "note" VARCHAR(300),
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "supplier_ledger_entries_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "purchases" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "supplier_id" UUID NOT NULL,
    "number" VARCHAR(40) NOT NULL,
    "invoice_ref" VARCHAR(80),
    "currency" CHAR(3) NOT NULL,
    "total" DECIMAL(18,4) NOT NULL,
    "note" VARCHAR(300),
    "idempotency_key" VARCHAR(128) NOT NULL,
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "purchases_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "purchase_items" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "purchase_id" UUID NOT NULL,
    "position" INTEGER NOT NULL DEFAULT 0,
    "variant_id" UUID NOT NULL,
    "product_name" VARCHAR(200) NOT NULL,
    "variant_name" VARCHAR(200) NOT NULL,
    "sku" VARCHAR(64) NOT NULL,
    "quantity" DECIMAL(18,3) NOT NULL,
    "unit_cost" DECIMAL(18,4) NOT NULL,
    "line_total" DECIMAL(18,4) NOT NULL,
    CONSTRAINT "purchase_items_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "purchase_payments" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "purchase_id" UUID NOT NULL,
    "account_id" UUID NOT NULL,
    "amount" DECIMAL(18,4) NOT NULL,
    "note" VARCHAR(300),
    "idempotency_key" VARCHAR(128) NOT NULL,
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "purchase_payments_pkey" PRIMARY KEY ("id")
);

-- ── Dépenses ────────────────────────────────────────────────────────────────
CREATE TABLE "expense_categories" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "name" VARCHAR(120) NOT NULL,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "expense_categories_pkey" PRIMARY KEY ("id")
);

CREATE TABLE "expenses" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID,
    "category_id" UUID NOT NULL,
    "account_id" UUID NOT NULL,
    "amount" DECIMAL(18,4) NOT NULL,
    "description" VARCHAR(300) NOT NULL,
    "expense_date" DATE NOT NULL,
    "status" VARCHAR(12) NOT NULL DEFAULT 'recorded',
    "void_reason" VARCHAR(300),
    "voided_at" TIMESTAMPTZ(6),
    "voided_by" UUID,
    "idempotency_key" VARCHAR(128) NOT NULL,
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "expenses_pkey" PRIMARY KEY ("id")
);

-- ── Ventes à crédit ─────────────────────────────────────────────────────────
ALTER TABLE "sales" ADD COLUMN "customer_id" UUID;
ALTER TABLE "sales" ADD COLUMN "credit_amount" DECIMAL(18,4) NOT NULL DEFAULT 0;

-- ── Index et unicités ───────────────────────────────────────────────────────
CREATE UNIQUE INDEX "customers_tenant_id_id_key" ON "customers"("tenant_id", "id");
CREATE INDEX "customers_tenant_id_name_idx" ON "customers"("tenant_id", "name");
CREATE INDEX "customer_ledger_entries_tenant_id_customer_id_created_at_idx" ON "customer_ledger_entries"("tenant_id", "customer_id", "created_at");
CREATE UNIQUE INDEX "customer_ledger_entries_tenant_id_idempotency_key_key" ON "customer_ledger_entries"("tenant_id", "idempotency_key");
CREATE UNIQUE INDEX "financial_accounts_tenant_id_id_key" ON "financial_accounts"("tenant_id", "id");
CREATE UNIQUE INDEX "financial_accounts_tenant_id_name_key" ON "financial_accounts"("tenant_id", "name");
CREATE INDEX "financial_transactions_tenant_id_account_id_created_at_idx" ON "financial_transactions"("tenant_id", "account_id", "created_at");
CREATE UNIQUE INDEX "financial_transactions_tenant_id_idempotency_key_key" ON "financial_transactions"("tenant_id", "idempotency_key");
CREATE INDEX "supplier_ledger_entries_tenant_id_supplier_id_created_at_idx" ON "supplier_ledger_entries"("tenant_id", "supplier_id", "created_at");
CREATE UNIQUE INDEX "purchases_tenant_id_id_key" ON "purchases"("tenant_id", "id");
CREATE UNIQUE INDEX "purchases_tenant_id_number_key" ON "purchases"("tenant_id", "number");
CREATE UNIQUE INDEX "purchases_tenant_id_idempotency_key_key" ON "purchases"("tenant_id", "idempotency_key");
CREATE INDEX "purchases_tenant_id_supplier_id_created_at_idx" ON "purchases"("tenant_id", "supplier_id", "created_at" DESC);
CREATE INDEX "purchase_items_tenant_id_purchase_id_idx" ON "purchase_items"("tenant_id", "purchase_id");
CREATE UNIQUE INDEX "purchase_payments_tenant_id_idempotency_key_key" ON "purchase_payments"("tenant_id", "idempotency_key");
CREATE INDEX "purchase_payments_tenant_id_purchase_id_idx" ON "purchase_payments"("tenant_id", "purchase_id");
CREATE UNIQUE INDEX "expense_categories_tenant_id_id_key" ON "expense_categories"("tenant_id", "id");
CREATE UNIQUE INDEX "expense_categories_tenant_id_name_key" ON "expense_categories"("tenant_id", "name");
CREATE UNIQUE INDEX "expenses_tenant_id_id_key" ON "expenses"("tenant_id", "id");
CREATE UNIQUE INDEX "expenses_tenant_id_idempotency_key_key" ON "expenses"("tenant_id", "idempotency_key");
CREATE INDEX "expenses_tenant_id_expense_date_idx" ON "expenses"("tenant_id", "expense_date");
CREATE INDEX "sales_tenant_id_customer_id_idx" ON "sales"("tenant_id", "customer_id");

-- ── Clés étrangères composites (tenant_id, id) ──────────────────────────────
ALTER TABLE "customers" ADD CONSTRAINT "customers_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "customer_ledger_entries" ADD CONSTRAINT "customer_ledger_entries_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "customer_ledger_entries" ADD CONSTRAINT "customer_ledger_entries_customer_fkey" FOREIGN KEY ("tenant_id", "customer_id") REFERENCES "customers"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "customer_ledger_entries" ADD CONSTRAINT "customer_ledger_entries_sale_fkey" FOREIGN KEY ("tenant_id", "sale_id") REFERENCES "sales"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "customer_ledger_entries" ADD CONSTRAINT "customer_ledger_entries_method_fkey" FOREIGN KEY ("tenant_id", "method_id") REFERENCES "payment_methods"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "customer_ledger_entries" ADD CONSTRAINT "customer_ledger_entries_account_fkey" FOREIGN KEY ("tenant_id", "account_id") REFERENCES "financial_accounts"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "financial_accounts" ADD CONSTRAINT "financial_accounts_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "financial_transactions" ADD CONSTRAINT "financial_transactions_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "financial_transactions" ADD CONSTRAINT "financial_transactions_account_fkey" FOREIGN KEY ("tenant_id", "account_id") REFERENCES "financial_accounts"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "supplier_ledger_entries" ADD CONSTRAINT "supplier_ledger_entries_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "supplier_ledger_entries" ADD CONSTRAINT "supplier_ledger_entries_supplier_fkey" FOREIGN KEY ("tenant_id", "supplier_id") REFERENCES "suppliers"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "supplier_ledger_entries" ADD CONSTRAINT "supplier_ledger_entries_purchase_fkey" FOREIGN KEY ("tenant_id", "purchase_id") REFERENCES "purchases"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "supplier_ledger_entries" ADD CONSTRAINT "supplier_ledger_entries_account_fkey" FOREIGN KEY ("tenant_id", "account_id") REFERENCES "financial_accounts"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchases" ADD CONSTRAINT "purchases_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchases" ADD CONSTRAINT "purchases_branch_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchases" ADD CONSTRAINT "purchases_supplier_fkey" FOREIGN KEY ("tenant_id", "supplier_id") REFERENCES "suppliers"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_items" ADD CONSTRAINT "purchase_items_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_items" ADD CONSTRAINT "purchase_items_purchase_fkey" FOREIGN KEY ("tenant_id", "purchase_id") REFERENCES "purchases"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_items" ADD CONSTRAINT "purchase_items_variant_fkey" FOREIGN KEY ("tenant_id", "variant_id") REFERENCES "product_variants"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_payments" ADD CONSTRAINT "purchase_payments_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_payments" ADD CONSTRAINT "purchase_payments_purchase_fkey" FOREIGN KEY ("tenant_id", "purchase_id") REFERENCES "purchases"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_payments" ADD CONSTRAINT "purchase_payments_account_fkey" FOREIGN KEY ("tenant_id", "account_id") REFERENCES "financial_accounts"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "expense_categories" ADD CONSTRAINT "expense_categories_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "expenses" ADD CONSTRAINT "expenses_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "expenses" ADD CONSTRAINT "expenses_branch_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "expenses" ADD CONSTRAINT "expenses_category_fkey" FOREIGN KEY ("tenant_id", "category_id") REFERENCES "expense_categories"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "expenses" ADD CONSTRAINT "expenses_account_fkey" FOREIGN KEY ("tenant_id", "account_id") REFERENCES "financial_accounts"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "sales" ADD CONSTRAINT "sales_customer_fkey" FOREIGN KEY ("tenant_id", "customer_id") REFERENCES "customers"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- ── Contraintes métier ──────────────────────────────────────────────────────
ALTER TABLE "customers"
  ADD CONSTRAINT "customers_name_chk" CHECK (length(btrim("name")) > 0),
  ADD CONSTRAINT "customers_credit_limit_chk" CHECK ("credit_limit" >= 0);
ALTER TABLE "customer_ledger_entries"
  ADD CONSTRAINT "customer_ledger_type_chk" CHECK ("type" IN ('sale_credit', 'payment', 'void_credit', 'adjustment')),
  ADD CONSTRAINT "customer_ledger_sign_chk" CHECK (
    ("type" = 'sale_credit' AND "amount" > 0) OR ("type" IN ('payment', 'void_credit') AND "amount" < 0) OR ("type" = 'adjustment' AND "amount" <> 0)
  ),
  ADD CONSTRAINT "customer_ledger_sale_chk" CHECK (("type" IN ('sale_credit', 'void_credit')) = ("sale_id" IS NOT NULL));
ALTER TABLE "financial_accounts"
  ADD CONSTRAINT "financial_accounts_kind_chk" CHECK ("kind" IN ('cash', 'bank', 'mobile', 'other')),
  ADD CONSTRAINT "financial_accounts_name_chk" CHECK (length(btrim("name")) > 0),
  ADD CONSTRAINT "financial_accounts_currency_chk" CHECK ("currency" ~ '^[A-Z]{3}$');
ALTER TABLE "financial_transactions"
  ADD CONSTRAINT "financial_transactions_kind_chk" CHECK ("kind" IN ('supplier_payment', 'customer_payment', 'expense', 'expense_void', 'adjustment')),
  ADD CONSTRAINT "financial_transactions_sign_chk" CHECK (
    ("kind" IN ('customer_payment', 'expense_void') AND "amount" > 0) OR ("kind" IN ('supplier_payment', 'expense') AND "amount" < 0) OR ("kind" = 'adjustment' AND "amount" <> 0)
  );
ALTER TABLE "supplier_ledger_entries"
  ADD CONSTRAINT "supplier_ledger_type_chk" CHECK ("type" IN ('purchase', 'payment', 'adjustment')),
  ADD CONSTRAINT "supplier_ledger_sign_chk" CHECK (
    ("type" = 'purchase' AND "amount" > 0) OR ("type" = 'payment' AND "amount" < 0) OR ("type" = 'adjustment' AND "amount" <> 0)
  );
ALTER TABLE "purchases"
  ADD CONSTRAINT "purchases_total_chk" CHECK ("total" > 0),
  ADD CONSTRAINT "purchases_currency_chk" CHECK ("currency" ~ '^[A-Z]{3}$'),
  ADD CONSTRAINT "purchases_key_chk" CHECK (length("idempotency_key") >= 8);
ALTER TABLE "purchase_items"
  ADD CONSTRAINT "purchase_items_chk" CHECK ("quantity" > 0 AND "unit_cost" >= 0 AND "line_total" >= 0);
ALTER TABLE "purchase_payments"
  ADD CONSTRAINT "purchase_payments_amount_chk" CHECK ("amount" > 0),
  ADD CONSTRAINT "purchase_payments_key_chk" CHECK (length("idempotency_key") >= 8);
ALTER TABLE "expense_categories" ADD CONSTRAINT "expense_categories_name_chk" CHECK (length(btrim("name")) > 0);
ALTER TABLE "expenses"
  ADD CONSTRAINT "expenses_amount_chk" CHECK ("amount" > 0),
  ADD CONSTRAINT "expenses_status_chk" CHECK (("status" IN ('recorded', 'voided')) AND (("status" = 'voided') = ("voided_at" IS NOT NULL))),
  ADD CONSTRAINT "expenses_key_chk" CHECK (length("idempotency_key") >= 8);

-- Vente à crédit : crédit = reste à payer ; la monnaie reste la part encaissée au-delà du total.
ALTER TABLE "sales" DROP CONSTRAINT "sales_amounts_chk";
ALTER TABLE "sales"
  ADD CONSTRAINT "sales_amounts_chk" CHECK (
    "subtotal" >= 0 AND "discount_total" >= 0 AND "tax_total" >= 0 AND "total" >= 0
    AND "total" = "subtotal" - "discount_total" + "tax_total"
    AND "credit_amount" >= 0
    AND "credit_amount" = GREATEST("total" - "tendered", 0)
    AND "change_given" = GREATEST("tendered" - "total", 0)
  ),
  ADD CONSTRAINT "sales_credit_customer_chk" CHECK ("credit_amount" = 0 OR "customer_id" IS NOT NULL);

-- ── Immuabilité ─────────────────────────────────────────────────────────────
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'customer_ledger_entries', 'financial_transactions', 'supplier_ledger_entries',
    'purchases', 'purchase_items', 'purchase_payments'
  ] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION "forbid_mutation"()', t || '_append_only_row', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE TRUNCATE ON %I FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"()', t || '_append_only_truncate', t);
  END LOOP;
END $$;

-- Une dépense n'est jamais supprimée ni modifiée ; seule son annulation (une fois) est permise.
CREATE FUNCTION "expenses_guard"() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF OLD."status" = 'voided' THEN
      RAISE EXCEPTION 'Une dépense annulée est figée' USING ERRCODE = 'restrict_violation';
    END IF;
    IF (to_jsonb(NEW) - 'status' - 'voided_at' - 'voided_by' - 'void_reason')
       IS DISTINCT FROM (to_jsonb(OLD) - 'status' - 'voided_at' - 'voided_by' - 'void_reason') THEN
      RAISE EXCEPTION 'Une dépense est immuable (seule l''annulation est permise)' USING ERRCODE = 'restrict_violation';
    END IF;
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'Les dépenses ne sont jamais supprimées : % interdit', TG_OP USING ERRCODE = 'restrict_violation';
END;
$$;
CREATE TRIGGER "expenses_guard_row" BEFORE UPDATE OR DELETE ON "expenses" FOR EACH ROW EXECUTE FUNCTION "expenses_guard"();
CREATE TRIGGER "expenses_guard_truncate" BEFORE TRUNCATE ON "expenses" FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"();

-- ── Row-Level Security ──────────────────────────────────────────────────────
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'customers', 'customer_ledger_entries', 'financial_accounts', 'financial_transactions',
    'supplier_ledger_entries', 'purchases', 'purchase_items', 'purchase_payments',
    'expense_categories', 'expenses'
  ] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format(
      'CREATE POLICY "tenant_isolation" ON %I USING ("tenant_id" = "app_current_tenant_id"()) WITH CHECK ("tenant_id" = "app_current_tenant_id"())',
      t
    );
  END LOOP;
END $$;

-- ── Permissions (identiques à src/access/catalog.ts) et rôles système existants ──
INSERT INTO "permissions" ("code", "description") VALUES
  ('customers.view', 'Consulter les clients et leurs soldes'),
  ('sales.credit', 'Vendre à crédit (dans la limite autorisée du client)')
ON CONFLICT ("code") DO NOTHING;

INSERT INTO "role_permissions" ("tenant_id", "role_id", "permission_id")
SELECT r."tenant_id", r."id", p."id"
FROM "roles" r
JOIN "permissions" p ON (
  (p."code" = 'customers.view' AND r."code" IN ('owner', 'admin', 'manager', 'cashier', 'accountant'))
  OR (p."code" = 'sales.credit' AND r."code" IN ('owner', 'admin', 'manager'))
)
ON CONFLICT DO NOTHING;

-- ── Privilèges ──────────────────────────────────────────────────────────────
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app') THEN
    GRANT SELECT, INSERT, UPDATE ON "customers", "financial_accounts" TO toppos_app;
    GRANT SELECT, INSERT, UPDATE, DELETE ON "expense_categories" TO toppos_app;
    GRANT SELECT, INSERT, UPDATE ON "expenses" TO toppos_app;
    GRANT SELECT, INSERT ON "customer_ledger_entries", "financial_transactions", "supplier_ledger_entries",
      "purchases", "purchase_items", "purchase_payments" TO toppos_app;
    REVOKE UPDATE, DELETE, TRUNCATE ON "customer_ledger_entries", "financial_transactions", "supplier_ledger_entries",
      "purchases", "purchase_items", "purchase_payments" FROM toppos_app;
    REVOKE DELETE, TRUNCATE ON "customers", "financial_accounts", "expenses" FROM toppos_app;
  END IF;
END $$;
