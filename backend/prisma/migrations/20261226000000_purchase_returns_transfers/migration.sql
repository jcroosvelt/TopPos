-- Retours fournisseur et annulation d'achat, virements entre comptes, transferts de stock entre succursales,
-- bons de commande. Toutes les tables : tenant_id, RLS forcée, FK composites. Voir ADR-011.

-- ── Contraintes élargies (journaux existants) ───────────────────────────────
ALTER TABLE "supplier_ledger_entries"
  DROP CONSTRAINT "supplier_ledger_type_chk",
  DROP CONSTRAINT "supplier_ledger_sign_chk";
ALTER TABLE "supplier_ledger_entries"
  ADD CONSTRAINT "supplier_ledger_type_chk" CHECK ("type" IN ('purchase', 'payment', 'adjustment', 'return', 'refund')),
  ADD CONSTRAINT "supplier_ledger_sign_chk" CHECK (
    ("type" IN ('purchase', 'refund') AND "amount" > 0) OR ("type" IN ('payment', 'return') AND "amount" < 0) OR ("type" = 'adjustment' AND "amount" <> 0)
  );

ALTER TABLE "financial_transactions"
  DROP CONSTRAINT "financial_transactions_kind_chk",
  DROP CONSTRAINT "financial_transactions_sign_chk";
ALTER TABLE "financial_transactions"
  ADD CONSTRAINT "financial_transactions_kind_chk" CHECK ("kind" IN (
    'supplier_payment', 'customer_payment', 'expense', 'expense_void', 'adjustment',
    'supplier_refund', 'transfer_in', 'transfer_out'
  )),
  ADD CONSTRAINT "financial_transactions_sign_chk" CHECK (
    ("kind" IN ('customer_payment', 'expense_void', 'supplier_refund', 'transfer_in') AND "amount" > 0)
    OR ("kind" IN ('supplier_payment', 'expense', 'transfer_out') AND "amount" < 0)
    OR ("kind" = 'adjustment' AND "amount" <> 0)
  );

ALTER TABLE "stock_movements" DROP CONSTRAINT "stock_movements_sign_chk";
ALTER TABLE "stock_movements"
  ADD CONSTRAINT "stock_movements_sign_chk" CHECK (
    ("type" IN ('initial', 'receipt', 'transfer_in') AND "quantity_delta" > 0)
    OR ("type" IN ('issue', 'loss', 'damage', 'supplier_return', 'transfer_out') AND "quantity_delta" < 0)
    OR "type" IN ('adjustment', 'count_correction')
  );

-- ── Retours fournisseur / annulation d'achat ────────────────────────────────
CREATE TABLE "purchase_returns" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "purchase_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "supplier_id" UUID NOT NULL,
    "number" VARCHAR(40) NOT NULL,
    "is_void" BOOLEAN NOT NULL DEFAULT false,
    "reason" VARCHAR(300) NOT NULL,
    "total" DECIMAL(18,4) NOT NULL,
    "debt_reduction" DECIMAL(18,4) NOT NULL,
    "refund_amount" DECIMAL(18,4) NOT NULL DEFAULT 0,
    "refund_account_id" UUID,
    "idempotency_key" VARCHAR(128) NOT NULL,
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "purchase_returns_pkey" PRIMARY KEY ("id")
);
CREATE TABLE "purchase_return_items" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "return_id" UUID NOT NULL,
    "variant_id" UUID NOT NULL,
    "quantity" DECIMAL(18,3) NOT NULL,
    "unit_cost" DECIMAL(18,4) NOT NULL,
    "line_total" DECIMAL(18,4) NOT NULL,
    CONSTRAINT "purchase_return_items_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "purchase_returns_tenant_id_id_key" ON "purchase_returns"("tenant_id", "id");
CREATE UNIQUE INDEX "purchase_returns_tenant_id_number_key" ON "purchase_returns"("tenant_id", "number");
CREATE UNIQUE INDEX "purchase_returns_tenant_id_idempotency_key_key" ON "purchase_returns"("tenant_id", "idempotency_key");
CREATE UNIQUE INDEX "purchase_returns_one_void" ON "purchase_returns"("tenant_id", "purchase_id") WHERE "is_void";
CREATE INDEX "purchase_returns_tenant_id_purchase_id_idx" ON "purchase_returns"("tenant_id", "purchase_id");
CREATE INDEX "purchase_return_items_tenant_id_return_id_idx" ON "purchase_return_items"("tenant_id", "return_id");
ALTER TABLE "purchase_returns" ADD CONSTRAINT "purchase_returns_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_returns" ADD CONSTRAINT "purchase_returns_purchase_fkey" FOREIGN KEY ("tenant_id", "purchase_id") REFERENCES "purchases"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_returns" ADD CONSTRAINT "purchase_returns_branch_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_returns" ADD CONSTRAINT "purchase_returns_supplier_fkey" FOREIGN KEY ("tenant_id", "supplier_id") REFERENCES "suppliers"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_returns" ADD CONSTRAINT "purchase_returns_account_fkey" FOREIGN KEY ("tenant_id", "refund_account_id") REFERENCES "financial_accounts"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_return_items" ADD CONSTRAINT "purchase_return_items_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_return_items" ADD CONSTRAINT "purchase_return_items_return_fkey" FOREIGN KEY ("tenant_id", "return_id") REFERENCES "purchase_returns"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_return_items" ADD CONSTRAINT "purchase_return_items_variant_fkey" FOREIGN KEY ("tenant_id", "variant_id") REFERENCES "product_variants"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_returns"
  ADD CONSTRAINT "purchase_returns_amounts_chk" CHECK (
    "total" > 0 AND "debt_reduction" >= 0 AND "refund_amount" >= 0
    AND "debt_reduction" + "refund_amount" = "total"
    AND (("refund_amount" > 0) = ("refund_account_id" IS NOT NULL))
  ),
  ADD CONSTRAINT "purchase_returns_reason_chk" CHECK (length(btrim("reason")) > 0),
  ADD CONSTRAINT "purchase_returns_key_chk" CHECK (length("idempotency_key") >= 8);
ALTER TABLE "purchase_return_items"
  ADD CONSTRAINT "purchase_return_items_chk" CHECK ("quantity" > 0 AND "unit_cost" >= 0 AND "line_total" >= 0);

-- ── Virements entre comptes ─────────────────────────────────────────────────
CREATE TABLE "account_transfers" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "from_account_id" UUID NOT NULL,
    "to_account_id" UUID NOT NULL,
    "amount" DECIMAL(18,4) NOT NULL,
    "note" VARCHAR(300),
    "idempotency_key" VARCHAR(128) NOT NULL,
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "account_transfers_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "account_transfers_tenant_id_idempotency_key_key" ON "account_transfers"("tenant_id", "idempotency_key");
CREATE INDEX "account_transfers_tenant_id_created_at_idx" ON "account_transfers"("tenant_id", "created_at" DESC);
ALTER TABLE "account_transfers" ADD CONSTRAINT "account_transfers_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "account_transfers" ADD CONSTRAINT "account_transfers_from_fkey" FOREIGN KEY ("tenant_id", "from_account_id") REFERENCES "financial_accounts"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "account_transfers" ADD CONSTRAINT "account_transfers_to_fkey" FOREIGN KEY ("tenant_id", "to_account_id") REFERENCES "financial_accounts"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "account_transfers"
  ADD CONSTRAINT "account_transfers_chk" CHECK ("amount" > 0 AND "from_account_id" <> "to_account_id"),
  ADD CONSTRAINT "account_transfers_key_chk" CHECK (length("idempotency_key") >= 8);

-- ── Transferts de stock entre succursales ───────────────────────────────────
CREATE TABLE "stock_transfers" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "number" VARCHAR(40) NOT NULL,
    "from_branch_id" UUID NOT NULL,
    "to_branch_id" UUID NOT NULL,
    "note" VARCHAR(300),
    "idempotency_key" VARCHAR(128) NOT NULL,
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "stock_transfers_pkey" PRIMARY KEY ("id")
);
CREATE TABLE "stock_transfer_items" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "transfer_id" UUID NOT NULL,
    "variant_id" UUID NOT NULL,
    "quantity" DECIMAL(18,3) NOT NULL,
    CONSTRAINT "stock_transfer_items_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "stock_transfers_tenant_id_id_key" ON "stock_transfers"("tenant_id", "id");
CREATE UNIQUE INDEX "stock_transfers_tenant_id_number_key" ON "stock_transfers"("tenant_id", "number");
CREATE UNIQUE INDEX "stock_transfers_tenant_id_idempotency_key_key" ON "stock_transfers"("tenant_id", "idempotency_key");
CREATE INDEX "stock_transfer_items_tenant_id_transfer_id_idx" ON "stock_transfer_items"("tenant_id", "transfer_id");
ALTER TABLE "stock_transfers" ADD CONSTRAINT "stock_transfers_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "stock_transfers" ADD CONSTRAINT "stock_transfers_from_fkey" FOREIGN KEY ("tenant_id", "from_branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "stock_transfers" ADD CONSTRAINT "stock_transfers_to_fkey" FOREIGN KEY ("tenant_id", "to_branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "stock_transfer_items" ADD CONSTRAINT "stock_transfer_items_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "stock_transfer_items" ADD CONSTRAINT "stock_transfer_items_transfer_fkey" FOREIGN KEY ("tenant_id", "transfer_id") REFERENCES "stock_transfers"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "stock_transfer_items" ADD CONSTRAINT "stock_transfer_items_variant_fkey" FOREIGN KEY ("tenant_id", "variant_id") REFERENCES "product_variants"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "stock_transfers"
  ADD CONSTRAINT "stock_transfers_chk" CHECK ("from_branch_id" <> "to_branch_id"),
  ADD CONSTRAINT "stock_transfers_key_chk" CHECK (length("idempotency_key") >= 8);
ALTER TABLE "stock_transfer_items" ADD CONSTRAINT "stock_transfer_items_chk" CHECK ("quantity" > 0);

-- ── Bons de commande ────────────────────────────────────────────────────────
CREATE TABLE "purchase_orders" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "supplier_id" UUID NOT NULL,
    "number" VARCHAR(40) NOT NULL,
    "status" VARCHAR(12) NOT NULL DEFAULT 'draft',
    "expected_date" DATE,
    "note" VARCHAR(300),
    "total" DECIMAL(18,4) NOT NULL,
    "received_purchase_id" UUID,
    "idempotency_key" VARCHAR(128) NOT NULL,
    "version" INTEGER NOT NULL DEFAULT 1,
    "actor_user_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "purchase_orders_pkey" PRIMARY KEY ("id")
);
CREATE TABLE "purchase_order_items" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "order_id" UUID NOT NULL,
    "position" INTEGER NOT NULL DEFAULT 0,
    "variant_id" UUID NOT NULL,
    "quantity" DECIMAL(18,3) NOT NULL,
    "unit_cost" DECIMAL(18,4) NOT NULL,
    "line_total" DECIMAL(18,4) NOT NULL,
    CONSTRAINT "purchase_order_items_pkey" PRIMARY KEY ("id")
);
CREATE UNIQUE INDEX "purchase_orders_tenant_id_id_key" ON "purchase_orders"("tenant_id", "id");
CREATE UNIQUE INDEX "purchase_orders_tenant_id_number_key" ON "purchase_orders"("tenant_id", "number");
CREATE UNIQUE INDEX "purchase_orders_tenant_id_idempotency_key_key" ON "purchase_orders"("tenant_id", "idempotency_key");
CREATE INDEX "purchase_orders_tenant_id_supplier_id_status_idx" ON "purchase_orders"("tenant_id", "supplier_id", "status");
CREATE INDEX "purchase_order_items_tenant_id_order_id_idx" ON "purchase_order_items"("tenant_id", "order_id");
ALTER TABLE "purchase_orders" ADD CONSTRAINT "purchase_orders_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_orders" ADD CONSTRAINT "purchase_orders_branch_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_orders" ADD CONSTRAINT "purchase_orders_supplier_fkey" FOREIGN KEY ("tenant_id", "supplier_id") REFERENCES "suppliers"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_orders" ADD CONSTRAINT "purchase_orders_purchase_fkey" FOREIGN KEY ("tenant_id", "received_purchase_id") REFERENCES "purchases"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_order_items" ADD CONSTRAINT "purchase_order_items_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_order_items" ADD CONSTRAINT "purchase_order_items_order_fkey" FOREIGN KEY ("tenant_id", "order_id") REFERENCES "purchase_orders"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_order_items" ADD CONSTRAINT "purchase_order_items_variant_fkey" FOREIGN KEY ("tenant_id", "variant_id") REFERENCES "product_variants"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "purchase_orders"
  ADD CONSTRAINT "purchase_orders_status_chk" CHECK (
    "status" IN ('draft', 'ordered', 'received', 'cancelled')
    AND (("status" = 'received') = ("received_purchase_id" IS NOT NULL))
  ),
  ADD CONSTRAINT "purchase_orders_total_chk" CHECK ("total" > 0),
  ADD CONSTRAINT "purchase_orders_key_chk" CHECK (length("idempotency_key") >= 8);
ALTER TABLE "purchase_order_items"
  ADD CONSTRAINT "purchase_order_items_chk" CHECK ("quantity" > 0 AND "unit_cost" >= 0 AND "line_total" >= 0);

-- ── Immuabilité ─────────────────────────────────────────────────────────────
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'purchase_returns', 'purchase_return_items', 'account_transfers',
    'stock_transfers', 'stock_transfer_items', 'purchase_order_items'
  ] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION "forbid_mutation"()', t || '_append_only_row', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE TRUNCATE ON %I FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"()', t || '_append_only_truncate', t);
  END LOOP;
END $$;

-- Un bon de commande ne change que de statut (draft → ordered → received, ou annulé) ; jamais supprimé.
CREATE FUNCTION "purchase_orders_guard"() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'UPDATE' THEN
    IF OLD."status" IN ('received', 'cancelled') THEN
      RAISE EXCEPTION 'Un bon de commande reçu ou annulé est figé' USING ERRCODE = 'restrict_violation';
    END IF;
    IF (to_jsonb(NEW) - 'status' - 'received_purchase_id' - 'version' - 'updated_at')
       IS DISTINCT FROM (to_jsonb(OLD) - 'status' - 'received_purchase_id' - 'version' - 'updated_at') THEN
      RAISE EXCEPTION 'Un bon de commande est immuable (seul son statut change)' USING ERRCODE = 'restrict_violation';
    END IF;
    IF NOT (
      (OLD."status" = 'draft' AND NEW."status" IN ('ordered', 'cancelled'))
      OR (OLD."status" = 'ordered' AND NEW."status" IN ('received', 'cancelled'))
    ) THEN
      RAISE EXCEPTION 'Transition de statut interdite : % → %', OLD."status", NEW."status" USING ERRCODE = 'restrict_violation';
    END IF;
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'Les bons de commande ne sont jamais supprimés : % interdit', TG_OP USING ERRCODE = 'restrict_violation';
END;
$$;
CREATE TRIGGER "purchase_orders_guard_row" BEFORE UPDATE OR DELETE ON "purchase_orders" FOR EACH ROW EXECUTE FUNCTION "purchase_orders_guard"();
CREATE TRIGGER "purchase_orders_guard_truncate" BEFORE TRUNCATE ON "purchase_orders" FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"();

-- ── Row-Level Security ──────────────────────────────────────────────────────
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'purchase_returns', 'purchase_return_items', 'account_transfers', 'stock_transfers',
    'stock_transfer_items', 'purchase_orders', 'purchase_order_items'
  ] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format(
      'CREATE POLICY "tenant_isolation" ON %I USING ("tenant_id" = "app_current_tenant_id"()) WITH CHECK ("tenant_id" = "app_current_tenant_id"())',
      t
    );
  END LOOP;
END $$;

-- ── Privilèges ──────────────────────────────────────────────────────────────
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app') THEN
    GRANT SELECT, INSERT ON "purchase_returns", "purchase_return_items", "account_transfers",
      "stock_transfers", "stock_transfer_items", "purchase_order_items" TO toppos_app;
    REVOKE UPDATE, DELETE, TRUNCATE ON "purchase_returns", "purchase_return_items", "account_transfers",
      "stock_transfers", "stock_transfer_items", "purchase_order_items" FROM toppos_app;
    GRANT SELECT, INSERT, UPDATE ON "purchase_orders" TO toppos_app;
    REVOKE DELETE, TRUNCATE ON "purchase_orders" FROM toppos_app;
  END IF;
END $$;
