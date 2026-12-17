-- Retour arrière de 20261220000000_catalog_and_stock (supprime TOUT le catalogue et les stocks).
-- À n'exécuter que sans données de production.
DROP TABLE IF EXISTS "stock_count_items", "stock_counts", "stock_movements", "inventories",
  "barcodes", "product_variants", "products", "suppliers", "brands", "categories", "units" CASCADE;
DROP TYPE IF EXISTS "StockMovementType", "StockCountStatus";
