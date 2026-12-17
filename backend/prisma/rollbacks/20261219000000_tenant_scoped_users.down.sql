-- Retour arrière de 20261219000000_tenant_scoped_users.
-- ÉCHOUE volontairement si un même e-mail existe dans plusieurs entreprises (fusion impossible
-- sans choisir quel mot de passe conserver : décision humaine requise).
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "users" GROUP BY "email" HAVING count(*) > 1) THEN
    RAISE EXCEPTION 'Retour arrière impossible : e-mails présents dans plusieurs entreprises.';
  END IF;
END $$;

DROP POLICY "tenant_isolation" ON "users";
ALTER TABLE "users" NO FORCE ROW LEVEL SECURITY;
ALTER TABLE "users" DISABLE ROW LEVEL SECURITY;

ALTER TABLE "refresh_sessions" DROP CONSTRAINT "refresh_sessions_tenant_id_user_id_fkey";
ALTER TABLE "refresh_sessions" ADD CONSTRAINT "refresh_sessions_user_id_fkey"
  FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "user_permissions" DROP CONSTRAINT "user_permissions_tenant_id_user_id_fkey";
ALTER TABLE "user_permissions" ADD CONSTRAINT "user_permissions_user_id_fkey"
  FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "memberships" DROP CONSTRAINT "memberships_tenant_id_user_id_fkey";
ALTER TABLE "memberships" ADD CONSTRAINT "memberships_user_id_fkey"
  FOREIGN KEY ("user_id") REFERENCES "users"("id") ON DELETE RESTRICT ON UPDATE CASCADE;
ALTER TABLE "users" DROP CONSTRAINT "users_tenant_id_fkey";

DROP INDEX "users_tenant_id_id_key";
DROP INDEX "users_tenant_id_email_key";
CREATE UNIQUE INDEX "users_email_key" ON "users"("email");
CREATE UNIQUE INDEX "memberships_user_id_key" ON "memberships"("user_id");
ALTER TABLE "users" DROP COLUMN "tenant_id";
