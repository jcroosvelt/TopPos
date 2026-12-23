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

/** Vente `s` d'un retour `r` (`sale_returns`) : recherche par clé unique, même contrainte. */
export const SALE_OF_RETURN = Prisma.sql`CROSS JOIN LATERAL (
  SELECT x.* FROM sales x
  WHERE x.tenant_id = r.tenant_id AND x.id = r.sale_id OFFSET 0) s`;

/** Ligne vendue `l` et vente `s` d'une ligne de retour `r` (`sale_return_lines`). */
export const SALE_OF_RETURN_LINE = Prisma.sql`CROSS JOIN LATERAL (
  SELECT x.* FROM sale_lines x
  WHERE x.tenant_id = r.tenant_id AND x.id = r.sale_line_id OFFSET 0) l
  CROSS JOIN LATERAL (
  SELECT x.* FROM sales x
  WHERE x.tenant_id = l.tenant_id AND x.id = l.sale_id OFFSET 0) s`;
