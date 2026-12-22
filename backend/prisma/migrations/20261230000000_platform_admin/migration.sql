-- Phase 7 — Administration centrale (éditeur) et licences. Voir ADR-016.
-- Les tables de la Phase 0 (client_companies, installations, licences…) n'avaient pas de RLS :
-- elles sont désormais réservées à l'éditeur (contexte `app.platform`), sauf lecture de SA propre
-- installation/licence par un commerce.

CREATE FUNCTION "app_is_platform"() RETURNS boolean
LANGUAGE sql STABLE AS $$
  SELECT COALESCE(current_setting('app.platform', true), '') = 'on'
$$;

-- ── Rattrapage : toute entreprise existante reçoit un dossier, une installation active et une licence sans échéance ──
-- (exécuté AVANT l'activation de la RLS ; le secret de ces licences de reprise est inconnu et inutilisable)
DO $$
DECLARE t RECORD; cid uuid; iid uuid;
BEGIN
  FOR t IN SELECT "id", "legal_name" FROM "tenants" tn
           WHERE NOT EXISTS (SELECT 1 FROM "installations" i WHERE i."tenant_id" = tn."id") LOOP
    INSERT INTO "client_companies" ("legal_name") VALUES (t."legal_name") RETURNING "id" INTO cid;
    INSERT INTO "installations" ("client_company_id", "tenant_id", "status") VALUES (cid, t."id", 'active') RETURNING "id" INTO iid;
    INSERT INTO "installation_licenses" ("installation_id", "status", "key_hash", "starts_at")
    VALUES (iid, 'active', md5(random()::text || iid::text) || md5(clock_timestamp()::text || iid::text), now());
  END LOOP;
END $$;

-- ── Nouvelles colonnes ──
ALTER TABLE "installation_licenses"
  ADD COLUMN "plan_name" VARCHAR(64),
  ADD COLUMN "key_hint" VARCHAR(8);
ALTER TABLE "installations"
  ADD COLUMN "suspended_reason" VARCHAR(300);

-- ── Comptes de l'éditeur ──
CREATE TABLE "platform_admins" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "email" VARCHAR(254) NOT NULL,
    "full_name" VARCHAR(200) NOT NULL,
    "password_hash" VARCHAR(255) NOT NULL,
    "status" VARCHAR(12) NOT NULL DEFAULT 'active',
    "must_change_password" BOOLEAN NOT NULL DEFAULT true,
    "failed_login_count" INTEGER NOT NULL DEFAULT 0,
    "locked_until" TIMESTAMPTZ(6),
    "last_login_at" TIMESTAMPTZ(6),
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updated_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "platform_admins_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "platform_admins_status_chk" CHECK ("status" IN ('active', 'suspended')),
    CONSTRAINT "platform_admins_email_chk" CHECK ("email" = lower("email"))
);
CREATE UNIQUE INDEX "platform_admins_email_key" ON "platform_admins"("email");

-- ── Journal d'audit de l'éditeur (ajout seul) ──
CREATE TABLE "platform_audit_logs" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "admin_id" UUID,
    "action" VARCHAR(80) NOT NULL,
    "entity_type" VARCHAR(40) NOT NULL,
    "entity_id" UUID,
    "installation_id" UUID,
    "details" JSONB,
    "request_id" VARCHAR(64),
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "platform_audit_logs_pkey" PRIMARY KEY ("id")
);
CREATE INDEX "platform_audit_logs_created_at_idx" ON "platform_audit_logs"("created_at" DESC);
CREATE INDEX "platform_audit_logs_installation_id_created_at_idx" ON "platform_audit_logs"("installation_id", "created_at" DESC);

-- ── Suivi support / mises à jour / sauvegardes d'une installation (ajout seul) ──
CREATE TABLE "support_records" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "installation_id" UUID NOT NULL,
    "kind" VARCHAR(16) NOT NULL,
    "summary" VARCHAR(300) NOT NULL,
    "details" TEXT,
    "admin_id" UUID,
    "created_at" TIMESTAMPTZ(6) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT "support_records_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "support_records_kind_chk" CHECK ("kind" IN ('note', 'incident', 'update', 'backup', 'support'))
);
CREATE INDEX "support_records_installation_id_created_at_idx" ON "support_records"("installation_id", "created_at" DESC);
ALTER TABLE "support_records"
  ADD CONSTRAINT "support_records_installation_id_fkey" FOREIGN KEY ("installation_id") REFERENCES "installations"("id") ON DELETE RESTRICT ON UPDATE CASCADE;

CREATE TRIGGER "platform_audit_logs_append_only_row" BEFORE UPDATE OR DELETE ON "platform_audit_logs" FOR EACH ROW EXECUTE FUNCTION "forbid_mutation"();
CREATE TRIGGER "platform_audit_logs_append_only_truncate" BEFORE TRUNCATE ON "platform_audit_logs" FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"();
CREATE TRIGGER "support_records_append_only_row" BEFORE UPDATE OR DELETE ON "support_records" FOR EACH ROW EXECUTE FUNCTION "forbid_mutation"();
CREATE TRIGGER "support_records_append_only_truncate" BEFORE TRUNCATE ON "support_records" FOR EACH STATEMENT EXECUTE FUNCTION "forbid_mutation"();

-- ── RLS : tables de l'éditeur ──
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'client_companies', 'installations', 'installation_licenses', 'license_events',
    'installation_modules', 'support_records', 'platform_admins', 'platform_audit_logs'
  ] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('ALTER TABLE %I FORCE ROW LEVEL SECURITY', t);
    EXECUTE format(
      'CREATE POLICY "platform_all" ON %I USING ("app_is_platform"()) WITH CHECK ("app_is_platform"())', t
    );
  END LOOP;
END $$;

-- L'éditeur voit et gère toutes les entreprises ; un commerce ne lit que SON installation, SA licence, SES modules.
CREATE POLICY "platform_all" ON "tenants" USING ("app_is_platform"()) WITH CHECK ("app_is_platform"());
CREATE POLICY "tenant_read_own" ON "installations" FOR SELECT USING ("tenant_id" = "app_current_tenant_id"());
CREATE POLICY "tenant_read_own" ON "installation_licenses" FOR SELECT USING (
  EXISTS (SELECT 1 FROM "installations" i WHERE i."id" = "installation_id" AND i."tenant_id" = "app_current_tenant_id"())
);
CREATE POLICY "tenant_read_own" ON "installation_modules" FOR SELECT USING (
  EXISTS (SELECT 1 FROM "installations" i WHERE i."id" = "installation_id" AND i."tenant_id" = "app_current_tenant_id"())
);

-- ── Droits du rôle applicatif sur les nouvelles tables ──
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app') THEN
    GRANT SELECT, INSERT, UPDATE, DELETE ON "platform_admins", "platform_audit_logs", "support_records" TO toppos_app;
    REVOKE UPDATE, DELETE, TRUNCATE ON "platform_audit_logs", "support_records" FROM toppos_app;
  END IF;
END $$;
