-- Restauration d'une sauvegarde et reprise des ventes bloquées (Phase 9, ADR-018).

-- Époque des données : changée après chaque restauration (scripts/after-restore.sql). Les appareils
-- qui en voient une nouvelle rechargent leur catalogue et renvoient leurs ventes déjà confirmées.
-- Table technique unique, sans donnée d'entreprise : lecture seule pour l'application.
CREATE TABLE "system_state" (
  "id" SMALLINT NOT NULL DEFAULT 1,
  "data_epoch" UUID NOT NULL DEFAULT gen_random_uuid(),
  "restored_at" TIMESTAMPTZ(6),
  CONSTRAINT "system_state_pkey" PRIMARY KEY ("id"),
  CONSTRAINT "system_state_single_row" CHECK ("id" = 1)
);
INSERT INTO "system_state" ("id") VALUES (1);

-- Vente saisie par un employé et envoyée par un responsable (employé suspendu, appareil révoqué).
ALTER TABLE "sync_operations" ADD COLUMN "original_user_id" UUID;
ALTER TABLE "sync_operations" ADD CONSTRAINT "sync_operations_tenant_id_original_user_id_fkey"
  FOREIGN KEY ("tenant_id", "original_user_id") REFERENCES "users"("tenant_id", "id")
  ON DELETE RESTRICT ON UPDATE CASCADE;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app') THEN
    GRANT SELECT ON "system_state" TO toppos_app;
    REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON "system_state" FROM toppos_app;
  END IF;
END $$;
