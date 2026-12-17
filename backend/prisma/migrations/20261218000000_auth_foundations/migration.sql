-- Phase 1 : fondations d'authentification et d'accès.

-- ── 1. Colonnes d'authentification ──────────────────────────────────────────
ALTER TABLE "refresh_sessions" ADD COLUMN     "last_used_at" TIMESTAMPTZ(6),
ADD COLUMN     "user_agent" VARCHAR(200);

ALTER TABLE "users" ADD COLUMN     "failed_login_count" INTEGER NOT NULL DEFAULT 0,
ADD COLUMN     "last_login_at" TIMESTAMPTZ(6),
ADD COLUMN     "locked_until" TIMESTAMPTZ(6),
ADD COLUMN     "must_change_password" BOOLEAN NOT NULL DEFAULT false,
ADD COLUMN     "password_changed_at" TIMESTAMPTZ(6);

ALTER TABLE "users"
  ADD CONSTRAINT "users_failed_login_count_chk" CHECK ("failed_login_count" >= 0);

-- Un compte = une entreprise (voir ADR-004). Empêche tout compte partagé entre tenants.
CREATE UNIQUE INDEX "memberships_user_id_key" ON "memberships"("user_id");

-- ── 2. Résolution du tenant à la connexion ─────────────────────────────────
-- Avant authentification, le tenant n'est pas encore connu : l'API ne peut donc pas poser
-- `app.tenant_id`. Elle pose `app.tenant_slug` (code entreprise saisi à la connexion) ; cette
-- politique en LECTURE SEULE n'expose que la ligne du tenant actif portant exactement ce slug.
-- Aucune fonction SECURITY DEFINER n'est nécessaire (le propriétaire est lui aussi soumis à FORCE RLS).
CREATE POLICY "tenant_slug_lookup" ON "tenants"
  FOR SELECT
  USING (
    "status" = 'active'
    AND "slug" = NULLIF(current_setting('app.tenant_slug', true), '')
  );

-- ── 3. Catalogue des permissions (données de référence, pas des données fictives) ──
-- Doit rester identique à src/access/catalog.ts (vérifié par test).
INSERT INTO "permissions" ("code", "description") VALUES
  ('sales.view',        'Consulter les ventes'),
  ('sales.create',      'Enregistrer des ventes'),
  ('sales.refund',      'Rembourser des ventes'),
  ('sales.cancel',      'Annuler des ventes'),
  ('products.view',     'Consulter le catalogue'),
  ('products.create',   'Créer des produits'),
  ('products.edit',     'Modifier des produits'),
  ('products.edit_price','Modifier les prix'),
  ('inventory.view',    'Consulter les stocks'),
  ('inventory.adjust',  'Ajuster les stocks'),
  ('purchases.manage',  'Gérer les achats et fournisseurs'),
  ('expenses.manage',   'Gérer les dépenses'),
  ('customers.manage',  'Gérer les clients et crédits'),
  ('cash.manage',       'Gérer les sessions de caisse'),
  ('reports.view',      'Consulter les rapports'),
  ('users.manage',      'Gérer les utilisateurs'),
  ('roles.manage',      'Gérer les rôles et permissions'),
  ('branches.manage',   'Gérer les succursales'),
  ('devices.manage',    'Gérer et révoquer les appareils'),
  ('settings.manage',   'Gérer les paramètres du commerce'),
  ('audit.view',        'Consulter le journal d''audit')
ON CONFLICT ("code") DO NOTHING;

-- Le catalogue est en lecture seule pour le rôle applicatif (il évolue uniquement par migration).
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app') THEN
    REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON "permissions" FROM toppos_app;
  END IF;
END $$;
