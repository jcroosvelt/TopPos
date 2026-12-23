-- Retour arrière : refuse dès que des données sectorielles existent (traçabilité des lots, commandes, ventes).
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "product_lots") OR EXISTS (SELECT 1 FROM "restaurant_orders")
    OR EXISTS (SELECT 1 FROM "variant_units") OR EXISTS (SELECT 1 FROM "price_tiers")
    OR EXISTS (SELECT 1 FROM "variant_options") OR EXISTS (SELECT 1 FROM "aisles")
    OR EXISTS (SELECT 1 FROM "sale_lines" WHERE "price_rule" IS NOT NULL OR "dimensions" IS NOT NULL) THEN
    RAISE EXCEPTION 'Retour arrière refusé : des données d''extensions sectorielles existent';
  END IF;
END $$;
DROP TABLE "restaurant_bills", "restaurant_order_items", "kitchen_tickets", "restaurant_orders", "dining_tables",
  "lot_movements", "lot_balances", "product_lots", "variant_plus", "scale_formats", "aisle_products", "aisles",
  "variant_options", "variant_units", "price_tiers";
DROP INDEX "stock_movements_tenant_id_id_key";
ALTER TABLE "sale_lines" DROP COLUMN "sale_unit_name", DROP COLUMN "sale_unit_quantity",
  DROP COLUMN "sale_unit_price", DROP COLUMN "dimensions", DROP COLUMN "price_rule";
ALTER TABLE "products" DROP COLUMN "track_lots", DROP COLUMN "measure_kind";
ALTER TABLE "customers" DROP COLUMN "price_group";
DELETE FROM "role_permissions" WHERE "permission_id" IN (SELECT "id" FROM "permissions" WHERE "code" = 'kitchen.manage');
DELETE FROM "user_permissions" WHERE "permission_id" IN (SELECT "id" FROM "permissions" WHERE "code" = 'kitchen.manage');
DELETE FROM "permissions" WHERE "code" = 'kitchen.manage';
