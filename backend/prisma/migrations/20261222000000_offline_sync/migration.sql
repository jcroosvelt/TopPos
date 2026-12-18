-- Phase 4 — offline-first : date réelle des ventes et résultat des opérations synchronisées.

-- Instant réel de la vente (horloge appareil, borné par le serveur) ; created_at reste l'enregistrement serveur.
ALTER TABLE "sales" ADD COLUMN "occurred_at" TIMESTAMPTZ(6) NOT NULL DEFAULT now();
UPDATE "sales" SET "occurred_at" = "created_at";

-- Résultat renvoyé à l'appareil pour une opération : rejeu identique sans nouvel effet.
ALTER TABLE "sync_operations" ADD COLUMN "result" JSONB;

CREATE INDEX "sales_tenant_id_occurred_at_idx" ON "sales"("tenant_id", "occurred_at");
