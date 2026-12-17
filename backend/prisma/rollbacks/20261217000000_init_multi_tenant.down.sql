-- Annulation de 20261217000000_init_multi_tenant.
-- À n'exécuter que sur un environnement SANS données de production (supprime toutes les tables).
-- Prisma ne gère pas les retours arrière : appliquer avec psql, puis retirer la ligne
-- correspondante de _prisma_migrations (ou utiliser `prisma migrate resolve --rolled-back`).
DROP SCHEMA public CASCADE;
CREATE SCHEMA public;
GRANT USAGE ON SCHEMA public TO PUBLIC;
