-- Retour arrière : PostgreSQL ne sait pas retirer une valeur d'enum. On refuse si elle est utilisée ;
-- sinon les valeurs inutilisées restent (inoffensives) et disparaissent avec le type lors du retour arrière de Phase 2.
DO $$
BEGIN
  IF to_regclass('public.stock_movements') IS NOT NULL AND EXISTS (
    SELECT 1 FROM "stock_movements" WHERE "type"::text IN ('supplier_return', 'transfer_out', 'transfer_in')
  ) THEN
    RAISE EXCEPTION 'Retour arrière refusé : des mouvements de retour fournisseur ou de transfert existent';
  END IF;
END $$;
