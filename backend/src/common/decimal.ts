import { Prisma } from '@prisma/client';
import { Matches } from 'class-validator';

/** Montant ≥ 0, 4 décimales max, transmis en CHAÎNE (jamais en nombre flottant JSON). */
export const MONEY_PATTERN = /^\d{1,14}(\.\d{1,4})?$/;
/** Quantité > ou = 0, 3 décimales max, transmise en chaîne. */
export const QUANTITY_PATTERN = /^\d{1,15}(\.\d{1,3})?$/;

export const IsMoney = () =>
  Matches(MONEY_PATTERN, { message: 'Montant invalide (décimal positif, 4 décimales maximum)' });
export const IsQuantity = () =>
  Matches(QUANTITY_PATTERN, {
    message: 'Quantité invalide (décimal positif, 3 décimales maximum)',
  });

export const dec = (value: string | number | Prisma.Decimal): Prisma.Decimal =>
  new Prisma.Decimal(value);
export const moneyOut = (value: Prisma.Decimal | null): string | null =>
  value === null ? null : value.toFixed(4);
export const qtyOut = (value: Prisma.Decimal): string => value.toFixed(3);
