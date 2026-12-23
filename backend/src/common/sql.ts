import { Prisma } from '@prisma/client';

/**
 * Lignes d'une vente `s`, à joindre aux agrégats de rapports.
 *
 * `LATERAL … OFFSET 0` impose une recherche par index pour chaque vente. Une jointure ordinaire
 * laisse le planificateur comparer chaque ligne à chaque vente (n²) quand ses statistiques datent
 * d'avant une forte croissance : 20 000 ventes prenaient alors plus d'une minute.
 */
export const LINES_OF_SALE = Prisma.sql`CROSS JOIN LATERAL (
  SELECT x.* FROM sale_lines x
  WHERE x.tenant_id = s.tenant_id AND x.sale_id = s.id OFFSET 0) l`;

/** Paiements d'une vente `s` : même contrainte que `LINES_OF_SALE`. */
export const PAYMENTS_OF_SALE = Prisma.sql`CROSS JOIN LATERAL (
  SELECT x.* FROM sale_payments x
  WHERE x.tenant_id = s.tenant_id AND x.sale_id = s.id OFFSET 0) p`;
