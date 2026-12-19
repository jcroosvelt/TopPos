-- Nouveaux types de mouvements de stock (retour fournisseur, transferts entre succursales).
-- Migration séparée : une valeur d'enum ajoutée ne peut pas servir dans la même transaction (contraintes de la suivante).
ALTER TYPE "StockMovementType" ADD VALUE IF NOT EXISTS 'supplier_return';
ALTER TYPE "StockMovementType" ADD VALUE IF NOT EXISTS 'transfer_out';
ALTER TYPE "StockMovementType" ADD VALUE IF NOT EXISTS 'transfer_in';
