-- Phase 8 : extensions sectorielles (boutique, supermarché, pharmacie, restaurant, quincaillerie, grossiste). Voir ADR-017.
-- AlterTable
ALTER TABLE "customers" ADD COLUMN     "price_group" VARCHAR(16) NOT NULL DEFAULT 'retail';

-- AlterTable
ALTER TABLE "products" ADD COLUMN     "measure_kind" VARCHAR(16),
ADD COLUMN     "track_lots" BOOLEAN NOT NULL DEFAULT false;

-- AlterTable
ALTER TABLE "sale_lines" ADD COLUMN     "dimensions" VARCHAR(80),
ADD COLUMN     "price_rule" VARCHAR(16),
ADD COLUMN     "sale_unit_name" VARCHAR(80),
ADD COLUMN     "sale_unit_price" DECIMAL(18,4),
ADD COLUMN     "sale_unit_quantity" DECIMAL(18,3);

-- CreateTable
CREATE TABLE "variant_options" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "variant_id" UUID NOT NULL,
    "name" VARCHAR(40) NOT NULL,
    "value" VARCHAR(80) NOT NULL,

    CONSTRAINT "variant_options_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "aisles" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "code" VARCHAR(16) NOT NULL,
    "name" VARCHAR(120) NOT NULL,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "version" INTEGER NOT NULL DEFAULT 1,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "aisles_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "aisle_products" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "aisle_id" UUID NOT NULL,
    "product_id" UUID NOT NULL,

    CONSTRAINT "aisle_products_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "scale_formats" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "prefix" CHAR(2) NOT NULL,
    "decimals" INTEGER NOT NULL DEFAULT 3,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "scale_formats_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "variant_plus" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "variant_id" UUID NOT NULL,
    "code" CHAR(5) NOT NULL,

    CONSTRAINT "variant_plus_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "product_lots" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "variant_id" UUID NOT NULL,
    "lot_number" VARCHAR(64) NOT NULL,
    "expiry_date" DATE,
    "is_blocked" BOOLEAN NOT NULL DEFAULT false,
    "block_reason" VARCHAR(300),
    "version" INTEGER NOT NULL DEFAULT 1,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "product_lots_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "lot_balances" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "lot_id" UUID NOT NULL,
    "quantity" DECIMAL(18,3) NOT NULL DEFAULT 0,

    CONSTRAINT "lot_balances_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "lot_movements" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "lot_id" UUID NOT NULL,
    "stock_movement_id" UUID,
    "sale_line_id" UUID,
    "quantity_delta" DECIMAL(18,3) NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "lot_movements_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "dining_tables" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "name" VARCHAR(40) NOT NULL,
    "area" VARCHAR(80),
    "seats" INTEGER NOT NULL DEFAULT 2,
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "version" INTEGER NOT NULL DEFAULT 1,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "dining_tables_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "restaurant_orders" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "table_id" UUID,
    "number" VARCHAR(40) NOT NULL,
    "kind" VARCHAR(16) NOT NULL,
    "status" VARCHAR(16) NOT NULL DEFAULT 'open',
    "guests" INTEGER NOT NULL DEFAULT 1,
    "note" VARCHAR(300),
    "cancel_reason" VARCHAR(300),
    "opened_by" UUID NOT NULL,
    "closed_at" TIMESTAMPTZ(6),
    "version" INTEGER NOT NULL DEFAULT 1,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "restaurant_orders_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "restaurant_order_items" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "order_id" UUID NOT NULL,
    "variant_id" UUID NOT NULL,
    "product_name" VARCHAR(200) NOT NULL,
    "quantity" DECIMAL(18,3) NOT NULL,
    "paid_quantity" DECIMAL(18,3) NOT NULL DEFAULT 0,
    "note" VARCHAR(200),
    "status" VARCHAR(16) NOT NULL DEFAULT 'pending',
    "cancel_reason" VARCHAR(300),
    "ticket_id" UUID,
    "created_by" UUID NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "restaurant_order_items_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "kitchen_tickets" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "branch_id" UUID NOT NULL,
    "order_id" UUID NOT NULL,
    "number" VARCHAR(40) NOT NULL,
    "status" VARCHAR(16) NOT NULL DEFAULT 'queued',
    "version" INTEGER NOT NULL DEFAULT 1,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "kitchen_tickets_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "restaurant_bills" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "order_id" UUID NOT NULL,
    "sale_id" UUID NOT NULL,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "restaurant_bills_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "variant_units" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "variant_id" UUID NOT NULL,
    "name" VARCHAR(80) NOT NULL,
    "factor" DECIMAL(18,3) NOT NULL,
    "sale_price" DECIMAL(18,4),
    "barcode" VARCHAR(64),
    "is_active" BOOLEAN NOT NULL DEFAULT true,
    "version" INTEGER NOT NULL DEFAULT 1,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "variant_units_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "price_tiers" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "tenant_id" UUID NOT NULL,
    "variant_id" UUID NOT NULL,
    "min_quantity" DECIMAL(18,3) NOT NULL,
    "unit_price" DECIMAL(18,4) NOT NULL,

    CONSTRAINT "price_tiers_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "variant_options_tenant_id_name_value_idx" ON "variant_options"("tenant_id", "name", "value");

-- CreateIndex
CREATE UNIQUE INDEX "variant_options_tenant_id_variant_id_name_key" ON "variant_options"("tenant_id", "variant_id", "name");

-- CreateIndex
CREATE UNIQUE INDEX "aisles_tenant_id_branch_id_id_key" ON "aisles"("tenant_id", "branch_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "aisles_tenant_id_branch_id_code_key" ON "aisles"("tenant_id", "branch_id", "code");

-- CreateIndex
CREATE INDEX "aisle_products_tenant_id_branch_id_aisle_id_idx" ON "aisle_products"("tenant_id", "branch_id", "aisle_id");

-- CreateIndex
CREATE UNIQUE INDEX "aisle_products_tenant_id_branch_id_product_id_key" ON "aisle_products"("tenant_id", "branch_id", "product_id");

-- CreateIndex
CREATE UNIQUE INDEX "scale_formats_tenant_id_prefix_key" ON "scale_formats"("tenant_id", "prefix");

-- CreateIndex
CREATE UNIQUE INDEX "variant_plus_tenant_id_variant_id_key" ON "variant_plus"("tenant_id", "variant_id");

-- CreateIndex
CREATE UNIQUE INDEX "variant_plus_tenant_id_code_key" ON "variant_plus"("tenant_id", "code");

-- CreateIndex
CREATE INDEX "product_lots_tenant_id_expiry_date_idx" ON "product_lots"("tenant_id", "expiry_date");

-- CreateIndex
CREATE UNIQUE INDEX "product_lots_tenant_id_id_key" ON "product_lots"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "product_lots_tenant_id_variant_id_lot_number_key" ON "product_lots"("tenant_id", "variant_id", "lot_number");

-- CreateIndex
CREATE INDEX "lot_balances_tenant_id_lot_id_idx" ON "lot_balances"("tenant_id", "lot_id");

-- CreateIndex
CREATE UNIQUE INDEX "lot_balances_tenant_id_branch_id_lot_id_key" ON "lot_balances"("tenant_id", "branch_id", "lot_id");

-- CreateIndex
CREATE INDEX "lot_movements_tenant_id_lot_id_created_at_idx" ON "lot_movements"("tenant_id", "lot_id", "created_at");

-- CreateIndex
CREATE INDEX "lot_movements_tenant_id_stock_movement_id_idx" ON "lot_movements"("tenant_id", "stock_movement_id");

-- CreateIndex
CREATE INDEX "lot_movements_tenant_id_sale_line_id_idx" ON "lot_movements"("tenant_id", "sale_line_id");

-- CreateIndex
CREATE UNIQUE INDEX "dining_tables_tenant_id_branch_id_id_key" ON "dining_tables"("tenant_id", "branch_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "dining_tables_tenant_id_branch_id_name_key" ON "dining_tables"("tenant_id", "branch_id", "name");

-- CreateIndex
CREATE INDEX "restaurant_orders_tenant_id_branch_id_status_created_at_idx" ON "restaurant_orders"("tenant_id", "branch_id", "status", "created_at");

-- CreateIndex
CREATE UNIQUE INDEX "restaurant_orders_tenant_id_id_key" ON "restaurant_orders"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "restaurant_orders_tenant_id_number_key" ON "restaurant_orders"("tenant_id", "number");

-- CreateIndex
CREATE INDEX "restaurant_order_items_tenant_id_order_id_idx" ON "restaurant_order_items"("tenant_id", "order_id");

-- CreateIndex
CREATE INDEX "restaurant_order_items_tenant_id_ticket_id_idx" ON "restaurant_order_items"("tenant_id", "ticket_id");

-- CreateIndex
CREATE INDEX "kitchen_tickets_tenant_id_branch_id_status_created_at_idx" ON "kitchen_tickets"("tenant_id", "branch_id", "status", "created_at");

-- CreateIndex
CREATE UNIQUE INDEX "kitchen_tickets_tenant_id_id_key" ON "kitchen_tickets"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "kitchen_tickets_tenant_id_number_key" ON "kitchen_tickets"("tenant_id", "number");

-- CreateIndex
CREATE INDEX "restaurant_bills_tenant_id_order_id_idx" ON "restaurant_bills"("tenant_id", "order_id");

-- CreateIndex
CREATE UNIQUE INDEX "restaurant_bills_tenant_id_sale_id_key" ON "restaurant_bills"("tenant_id", "sale_id");

-- CreateIndex
CREATE UNIQUE INDEX "variant_units_tenant_id_id_key" ON "variant_units"("tenant_id", "id");

-- CreateIndex
CREATE UNIQUE INDEX "variant_units_tenant_id_variant_id_name_key" ON "variant_units"("tenant_id", "variant_id", "name");

-- CreateIndex
CREATE UNIQUE INDEX "variant_units_tenant_id_barcode_key" ON "variant_units"("tenant_id", "barcode");

-- CreateIndex
CREATE UNIQUE INDEX "price_tiers_tenant_id_variant_id_min_quantity_key" ON "price_tiers"("tenant_id", "variant_id", "min_quantity");

-- CreateIndex
CREATE UNIQUE INDEX "stock_movements_tenant_id_id_key" ON "stock_movements"("tenant_id", "id");

-- AddForeignKey
ALTER TABLE "variant_options" ADD CONSTRAINT "variant_options_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "variant_options" ADD CONSTRAINT "variant_options_tenant_id_variant_id_fkey" FOREIGN KEY ("tenant_id", "variant_id") REFERENCES "product_variants"("tenant_id", "id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "aisles" ADD CONSTRAINT "aisles_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "aisles" ADD CONSTRAINT "aisles_tenant_id_branch_id_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "aisle_products" ADD CONSTRAINT "aisle_products_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "aisle_products" ADD CONSTRAINT "aisle_products_tenant_id_branch_id_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "aisle_products" ADD CONSTRAINT "aisle_products_tenant_id_branch_id_aisle_id_fkey" FOREIGN KEY ("tenant_id", "branch_id", "aisle_id") REFERENCES "aisles"("tenant_id", "branch_id", "id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "aisle_products" ADD CONSTRAINT "aisle_products_tenant_id_product_id_fkey" FOREIGN KEY ("tenant_id", "product_id") REFERENCES "products"("tenant_id", "id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "scale_formats" ADD CONSTRAINT "scale_formats_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "variant_plus" ADD CONSTRAINT "variant_plus_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "variant_plus" ADD CONSTRAINT "variant_plus_tenant_id_variant_id_fkey" FOREIGN KEY ("tenant_id", "variant_id") REFERENCES "product_variants"("tenant_id", "id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "product_lots" ADD CONSTRAINT "product_lots_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "product_lots" ADD CONSTRAINT "product_lots_tenant_id_variant_id_fkey" FOREIGN KEY ("tenant_id", "variant_id") REFERENCES "product_variants"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "lot_balances" ADD CONSTRAINT "lot_balances_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "lot_balances" ADD CONSTRAINT "lot_balances_tenant_id_branch_id_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "lot_balances" ADD CONSTRAINT "lot_balances_tenant_id_lot_id_fkey" FOREIGN KEY ("tenant_id", "lot_id") REFERENCES "product_lots"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "lot_movements" ADD CONSTRAINT "lot_movements_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "lot_movements" ADD CONSTRAINT "lot_movements_tenant_id_branch_id_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "lot_movements" ADD CONSTRAINT "lot_movements_tenant_id_lot_id_fkey" FOREIGN KEY ("tenant_id", "lot_id") REFERENCES "product_lots"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "lot_movements" ADD CONSTRAINT "lot_movements_tenant_id_stock_movement_id_fkey" FOREIGN KEY ("tenant_id", "stock_movement_id") REFERENCES "stock_movements"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "lot_movements" ADD CONSTRAINT "lot_movements_tenant_id_sale_line_id_fkey" FOREIGN KEY ("tenant_id", "sale_line_id") REFERENCES "sale_lines"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "dining_tables" ADD CONSTRAINT "dining_tables_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "dining_tables" ADD CONSTRAINT "dining_tables_tenant_id_branch_id_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "restaurant_orders" ADD CONSTRAINT "restaurant_orders_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "restaurant_orders" ADD CONSTRAINT "restaurant_orders_tenant_id_branch_id_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "restaurant_orders" ADD CONSTRAINT "restaurant_orders_tenant_id_branch_id_table_id_fkey" FOREIGN KEY ("tenant_id", "branch_id", "table_id") REFERENCES "dining_tables"("tenant_id", "branch_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "restaurant_order_items" ADD CONSTRAINT "restaurant_order_items_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "restaurant_order_items" ADD CONSTRAINT "restaurant_order_items_tenant_id_order_id_fkey" FOREIGN KEY ("tenant_id", "order_id") REFERENCES "restaurant_orders"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "restaurant_order_items" ADD CONSTRAINT "restaurant_order_items_tenant_id_variant_id_fkey" FOREIGN KEY ("tenant_id", "variant_id") REFERENCES "product_variants"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "restaurant_order_items" ADD CONSTRAINT "restaurant_order_items_tenant_id_ticket_id_fkey" FOREIGN KEY ("tenant_id", "ticket_id") REFERENCES "kitchen_tickets"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "kitchen_tickets" ADD CONSTRAINT "kitchen_tickets_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "kitchen_tickets" ADD CONSTRAINT "kitchen_tickets_tenant_id_branch_id_fkey" FOREIGN KEY ("tenant_id", "branch_id") REFERENCES "branches"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "kitchen_tickets" ADD CONSTRAINT "kitchen_tickets_tenant_id_order_id_fkey" FOREIGN KEY ("tenant_id", "order_id") REFERENCES "restaurant_orders"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "restaurant_bills" ADD CONSTRAINT "restaurant_bills_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "restaurant_bills" ADD CONSTRAINT "restaurant_bills_tenant_id_order_id_fkey" FOREIGN KEY ("tenant_id", "order_id") REFERENCES "restaurant_orders"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "restaurant_bills" ADD CONSTRAINT "restaurant_bills_tenant_id_sale_id_fkey" FOREIGN KEY ("tenant_id", "sale_id") REFERENCES "sales"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "variant_units" ADD CONSTRAINT "variant_units_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "variant_units" ADD CONSTRAINT "variant_units_tenant_id_variant_id_fkey" FOREIGN KEY ("tenant_id", "variant_id") REFERENCES "product_variants"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "price_tiers" ADD CONSTRAINT "price_tiers_tenant_id_fkey" FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "price_tiers" ADD CONSTRAINT "price_tiers_tenant_id_variant_id_fkey" FOREIGN KEY ("tenant_id", "variant_id") REFERENCES "product_variants"("tenant_id", "id") ON DELETE CASCADE ON UPDATE CASCADE;


-- ── Contraintes métier ───────────────────────────────────────────────────────
ALTER TABLE "customers" ADD CONSTRAINT "customers_price_group_chk" CHECK ("price_group" IN ('retail', 'wholesale'));
ALTER TABLE "products" ADD CONSTRAINT "products_measure_kind_chk" CHECK ("measure_kind" IS NULL OR "measure_kind" IN ('length', 'area'));
ALTER TABLE "sale_lines"
  ADD CONSTRAINT "sale_lines_unit_chk" CHECK (
    ("sale_unit_name" IS NULL AND "sale_unit_quantity" IS NULL AND "sale_unit_price" IS NULL)
    OR ("sale_unit_name" IS NOT NULL AND "sale_unit_quantity" > 0 AND "sale_unit_price" >= 0)
  ),
  ADD CONSTRAINT "sale_lines_price_rule_chk" CHECK ("price_rule" IS NULL OR "price_rule" IN ('tier', 'wholesale', 'unit'));
ALTER TABLE "scale_formats" ADD CONSTRAINT "scale_formats_chk" CHECK ("prefix" ~ '^2[0-9]$' AND "decimals" BETWEEN 0 AND 3);
ALTER TABLE "variant_plus" ADD CONSTRAINT "variant_plus_code_chk" CHECK ("code" ~ '^[0-9]{5}$');
ALTER TABLE "lot_balances" ADD CONSTRAINT "lot_balances_quantity_chk" CHECK ("quantity" >= 0);
ALTER TABLE "lot_movements" ADD CONSTRAINT "lot_movements_delta_chk" CHECK ("quantity_delta" <> 0);
ALTER TABLE "dining_tables" ADD CONSTRAINT "dining_tables_seats_chk" CHECK ("seats" BETWEEN 1 AND 200);
ALTER TABLE "restaurant_orders"
  ADD CONSTRAINT "restaurant_orders_kind_chk" CHECK (("kind" = 'dine_in' AND "table_id" IS NOT NULL) OR ("kind" = 'takeaway' AND "table_id" IS NULL)),
  ADD CONSTRAINT "restaurant_orders_status_chk" CHECK ("status" IN ('open', 'closed', 'cancelled')),
  ADD CONSTRAINT "restaurant_orders_guests_chk" CHECK ("guests" BETWEEN 1 AND 500);
-- Une seule commande ouverte par table.
CREATE UNIQUE INDEX "restaurant_orders_one_open_per_table" ON "restaurant_orders"("tenant_id", "table_id")
  WHERE "status" = 'open' AND "table_id" IS NOT NULL;
ALTER TABLE "restaurant_order_items"
  ADD CONSTRAINT "restaurant_order_items_quantity_chk" CHECK ("quantity" > 0 AND "paid_quantity" >= 0 AND "paid_quantity" <= "quantity"),
  ADD CONSTRAINT "restaurant_order_items_status_chk" CHECK ("status" IN ('pending', 'sent', 'cancelled') AND ("status" <> 'cancelled' OR "paid_quantity" = 0));
ALTER TABLE "kitchen_tickets" ADD CONSTRAINT "kitchen_tickets_status_chk" CHECK ("status" IN ('queued', 'preparing', 'ready', 'served', 'cancelled'));
ALTER TABLE "variant_units" ADD CONSTRAINT "variant_units_chk" CHECK ("factor" > 0 AND ("sale_price" IS NULL OR "sale_price" >= 0));
ALTER TABLE "price_tiers" ADD CONSTRAINT "price_tiers_chk" CHECK ("min_quantity" > 0 AND "unit_price" >= 0);

-- ── Journaux en ajout seul ; dossiers jamais supprimés ───────────────────────
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['lot_movements', 'restaurant_bills'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION "forbid_mutation"()', t || '_append_only_row', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE TRUNCATE ON %I FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"()', t || '_append_only_truncate', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['product_lots', 'lot_balances', 'restaurant_orders', 'restaurant_order_items', 'kitchen_tickets'] LOOP
    EXECUTE format('CREATE TRIGGER %I BEFORE DELETE ON %I FOR EACH ROW EXECUTE FUNCTION "forbid_mutation"()', t || '_no_delete', t);
    EXECUTE format('CREATE TRIGGER %I BEFORE TRUNCATE ON %I FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"()', t || '_no_truncate', t);
  END LOOP;
END $$;

-- ── Isolation multi-tenant ───────────────────────────────────────────────────
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'variant_options', 'aisles', 'aisle_products', 'scale_formats', 'variant_plus',
    'product_lots', 'lot_balances', 'lot_movements',
    'dining_tables', 'restaurant_orders', 'restaurant_order_items', 'kitchen_tickets', 'restaurant_bills',
    'variant_units', 'price_tiers'
  ] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format(
      'CREATE POLICY "tenant_isolation" ON %I USING ("tenant_id" = "app_current_tenant_id"()) WITH CHECK ("tenant_id" = "app_current_tenant_id"())',
      t
    );
  END LOOP;
END $$;

-- ── Permission « cuisine » (écran des bons, sans accès aux ventes) ───────────
INSERT INTO "permissions" ("code", "description") VALUES ('kitchen.manage', 'Suivre les bons de cuisine')
ON CONFLICT ("code") DO NOTHING;
INSERT INTO "role_permissions" ("tenant_id", "role_id", "permission_id")
SELECT r."tenant_id", r."id", p."id"
FROM "roles" r
JOIN "permissions" p ON p."code" = 'kitchen.manage'
WHERE r."is_system" AND r."code" IN ('owner', 'admin', 'manager', 'waiter')
ON CONFLICT DO NOTHING;

-- ── Privilèges ───────────────────────────────────────────────────────────────
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app') THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON "variant_options", "aisle_products", "scale_formats", "variant_plus", "price_tiers" TO toppos_app;
    GRANT SELECT, INSERT, UPDATE ON "aisles", "dining_tables", "variant_units", "product_lots", "lot_balances",
      "restaurant_orders", "restaurant_order_items", "kitchen_tickets" TO toppos_app;
    REVOKE DELETE, TRUNCATE ON "aisles", "dining_tables", "variant_units", "product_lots", "lot_balances",
      "restaurant_orders", "restaurant_order_items", "kitchen_tickets" FROM toppos_app;
    GRANT SELECT, INSERT ON "lot_movements", "restaurant_bills" TO toppos_app;
    REVOKE UPDATE, DELETE, TRUNCATE ON "lot_movements", "restaurant_bills" FROM toppos_app;
  END IF;
END $$;
