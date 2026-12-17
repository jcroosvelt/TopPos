-- Crée le rôle applicatif utilisé par l'API (non propriétaire, sans BYPASSRLS).
-- Usage : psql "$DIRECT_URL" -v app_password="$TOPPOS_APP_PASSWORD" -f scripts/create-app-role.sql
-- Le mot de passe est fourni à l'exécution, jamais écrit dans ce fichier.
SELECT format('CREATE ROLE toppos_app LOGIN NOBYPASSRLS NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD %L', :'app_password')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'toppos_app')
\gexec
