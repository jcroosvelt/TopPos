import { BadRequestException } from '@nestjs/common';
import { Prisma } from '@prisma/client';
import { dec, roundMoney } from '../common/decimal';

/** Montant saisi : > 0 (sauf `allowZero`) et au plus 2 décimales (pas d'arrondi silencieux). */
export function parseAmount(value: string, field: string, allowZero = false): Prisma.Decimal {
  const d = dec(value);
  if (!roundMoney(d).equals(d)) {
    throw new BadRequestException({
      code: 'amount_precision',
      message: `${field} : 2 décimales maximum.`,
    });
  }
  if (d.lt(0) || (!allowZero && d.isZero())) {
    throw new BadRequestException({
      code: 'invalid_amount',
      message: `${field} : montant invalide.`,
    });
  }
  return d;
}

export const money = (value: Prisma.Decimal): string => value.toFixed(4);
