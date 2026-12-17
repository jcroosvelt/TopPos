-- Annulation de 20261218000000_auth_foundations (environnements SANS données de production).
DROP INDEX IF EXISTS "memberships_user_id_key";
DROP POLICY IF EXISTS "tenant_slug_lookup" ON "tenants";
DELETE FROM "permissions" WHERE "code" IN (
  'sales.view','sales.create','sales.refund','sales.cancel','products.view','products.create',
  'products.edit','products.edit_price','inventory.view','inventory.adjust','purchases.manage',
  'expenses.manage','customers.manage','cash.manage','reports.view','users.manage','roles.manage',
  'branches.manage','devices.manage','settings.manage','audit.view'
);
ALTER TABLE "users" DROP CONSTRAINT IF EXISTS "users_failed_login_count_chk";
ALTER TABLE "users" DROP COLUMN "failed_login_count", DROP COLUMN "last_login_at",
  DROP COLUMN "locked_until", DROP COLUMN "must_change_password", DROP COLUMN "password_changed_at";
ALTER TABLE "refresh_sessions" DROP COLUMN "last_used_at", DROP COLUMN "user_agent";
