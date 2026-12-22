-- Retour arrière de la Phase 7 : refuse s'il existe des comptes éditeur ou des enregistrements d'audit/support.
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM "platform_admins") OR EXISTS (SELECT 1 FROM "platform_audit_logs")
     OR EXISTS (SELECT 1 FROM "support_records") THEN
    RAISE EXCEPTION 'Retour arrière refusé : des données d''administration centrale existent';
  END IF;
END $$;
DROP POLICY "tenant_read_own" ON "installation_modules";
DROP POLICY "tenant_read_own" ON "installation_licenses";
DROP POLICY "tenant_read_own" ON "installations";
DROP POLICY "platform_all" ON "tenants";
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'client_companies', 'installations', 'installation_licenses', 'license_events',
    'installation_modules'
  ] LOOP
    EXECUTE format('DROP POLICY "platform_all" ON %I', t);
    EXECUTE format('ALTER TABLE %I NO FORCE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %I DISABLE ROW LEVEL SECURITY', t);
  END LOOP;
END $$;
DROP TABLE "support_records";
DROP TABLE "platform_audit_logs";
DROP TABLE "platform_admins";
ALTER TABLE "installations" DROP COLUMN "suspended_reason";
ALTER TABLE "installation_licenses" DROP COLUMN "plan_name", DROP COLUMN "key_hint";
DROP FUNCTION "app_is_platform"();
