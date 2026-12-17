-- Phase 1 (révision) : identifiants propres à chaque entreprise (ADR-004).
-- Avant : `users` global (un compte = une entreprise, pour éviter qu'un administrateur n'agisse
-- sur le mot de passe d'un compte partagé). Après : `users` appartient à UN tenant ; le même
-- e-mail peut exister dans plusieurs entreprises avec des mots de passe indépendants.

-- ── 1. Rattachement des comptes existants à leur entreprise ────────────────
ALTER TABLE "users" ADD COLUMN "tenant_id" UUID;
UPDATE "users" u SET "tenant_id" = m."tenant_id" FROM "memberships" m WHERE m."user_id" = u."id";
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "users" WHERE "tenant_id" IS NULL) THEN
    RAISE EXCEPTION 'Migration interrompue : des comptes sans appartenance existent (à traiter avant migration).';
  END IF;
END $$;
ALTER TABLE "users" ALTER COLUMN "tenant_id" SET NOT NULL;

-- ── 2. Unicités ────────────────────────────────────────────────────────────
DROP INDEX "users_email_key";
DROP INDEX "memberships_user_id_key";
CREATE UNIQUE INDEX "users_tenant_id_email_key" ON "users"("tenant_id", "email");
CREATE UNIQUE INDEX "users_tenant_id_id_key" ON "users"("tenant_id", "id");

-- ── 3. Clés étrangères composites (un compte ne peut être référencé que dans son tenant) ──
ALTER TABLE "users" ADD CONSTRAINT "users_tenant_id_fkey"
  FOREIGN KEY ("tenant_id") REFERENCES "tenants"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "memberships" DROP CONSTRAINT "memberships_user_id_fkey";
ALTER TABLE "memberships" ADD CONSTRAINT "memberships_tenant_id_user_id_fkey"
  FOREIGN KEY ("tenant_id", "user_id") REFERENCES "users"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "user_permissions" DROP CONSTRAINT "user_permissions_user_id_fkey";
ALTER TABLE "user_permissions" ADD CONSTRAINT "user_permissions_tenant_id_user_id_fkey"
  FOREIGN KEY ("tenant_id", "user_id") REFERENCES "users"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "refresh_sessions" DROP CONSTRAINT "refresh_sessions_user_id_fkey";
ALTER TABLE "refresh_sessions" ADD CONSTRAINT "refresh_sessions_tenant_id_user_id_fkey"
  FOREIGN KEY ("tenant_id", "user_id") REFERENCES "users"("tenant_id", "id") ON DELETE RESTRICT ON UPDATE CASCADE;

-- ── 4. RLS forcée sur `users` ──────────────────────────────────────────────
ALTER TABLE "users" ENABLE ROW LEVEL SECURITY;
ALTER TABLE "users" FORCE ROW LEVEL SECURITY;
CREATE POLICY "tenant_isolation" ON "users"
  USING ("tenant_id" = "app_current_tenant_id"())
  WITH CHECK ("tenant_id" = "app_current_tenant_id"());
