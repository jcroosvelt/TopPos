import { IsIn, IsOptional, IsUUID, Matches } from 'class-validator';

const DATE = /^\d{4}-\d{2}-\d{2}$/;

export const REPORT_FORMATS = ['json', 'csv', 'xlsx', 'pdf'] as const;
export type ReportFormat = (typeof REPORT_FORMATS)[number];

export const SALES_GROUPS = ['day', 'cashier', 'branch', 'product', 'category', 'payment'] as const;
export type SalesGroup = (typeof SALES_GROUPS)[number];
export const PURCHASE_GROUPS = ['day', 'supplier'] as const;
export type PurchaseGroup = (typeof PURCHASE_GROUPS)[number];
export const EXPENSE_GROUPS = ['day', 'category'] as const;
export type ExpenseGroup = (typeof EXPENSE_GROUPS)[number];

/** Filtres communs : période (jours UTC, bornes incluses) et succursale. */
export class PeriodQuery {
  @IsOptional() @Matches(DATE) from?: string;
  @IsOptional() @Matches(DATE) to?: string;
  @IsOptional() @IsUUID() branchId?: string;
  @IsOptional() @IsIn(REPORT_FORMATS) format?: ReportFormat;
}

export class SalesReportQuery extends PeriodQuery {
  @IsOptional() @IsIn(SALES_GROUPS) groupBy?: SalesGroup;
}

export class PurchasesReportQuery extends PeriodQuery {
  @IsOptional() @IsIn(PURCHASE_GROUPS) groupBy?: PurchaseGroup;
}

export class ExpensesReportQuery extends PeriodQuery {
  @IsOptional() @IsIn(EXPENSE_GROUPS) groupBy?: ExpenseGroup;
}

export class StockReportQuery {
  @IsOptional() @IsUUID() branchId?: string;
  @IsOptional() @IsIn(['true', 'false']) lowOnly?: 'true' | 'false';
  @IsOptional() @IsIn(REPORT_FORMATS) format?: ReportFormat;
}

export class DebtsReportQuery {
  @IsOptional() @IsIn(['customers', 'suppliers']) kind?: 'customers' | 'suppliers';
  @IsOptional() @IsIn(REPORT_FORMATS) format?: ReportFormat;
}

export class AgedDebtsQuery {
  @IsOptional() @IsIn(['customers', 'suppliers']) kind?: 'customers' | 'suppliers';
  /** Date d'arrêté (jour du commerce) ; par défaut aujourd'hui. */
  @IsOptional() @Matches(DATE) asOf?: string;
  @IsOptional() @IsIn(REPORT_FORMATS) format?: ReportFormat;
}

export class DashboardQuery {
  @IsOptional() @Matches(DATE) date?: string;
  @IsOptional() @IsUUID() branchId?: string;
}
