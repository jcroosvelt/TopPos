import { Controller, Get, Header, Query, Res, StreamableFile, UseGuards } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Response } from 'express';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { ExportFormatGuard } from './export-format.guard';
import { toCsv } from './csv';
import { toPdf } from './pdf';
import { toXlsx } from './xlsx';
import {
  AgedDebtsQuery,
  DashboardQuery,
  DebtsReportQuery,
  ExpensesReportQuery,
  PeriodQuery,
  PurchasesReportQuery,
  SalesReportQuery,
  StockReportQuery,
} from './dto/reports.dto';
import type { ReportTable } from './report-types';
import { ReportsService } from './reports.service';

/** JSON, ou fichier (CSV, XLSX, PDF) : même permission, mêmes filtres, mêmes chiffres. */
function out(res: Response, name: string, format: string | undefined, t: ReportTable) {
  if (format !== 'csv' && format !== 'xlsx' && format !== 'pdf') return t;
  const file =
    format === 'csv'
      ? { type: 'text/csv; charset=utf-8', body: Buffer.from(toCsv(t), 'utf8') }
      : format === 'xlsx'
        ? {
            type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            body: toXlsx(t),
          }
        : { type: 'application/pdf', body: toPdf(t) };
  res.set({
    'Content-Type': file.type,
    'Content-Disposition': `attachment; filename="${name}.${format}"`,
    'Cache-Control': 'no-store',
  });
  return new StreamableFile(file.body);
}

@ApiTags('reports')
@ApiBearerAuth()
@UseGuards(ExportFormatGuard)
@Controller()
export class ReportsController {
  constructor(private readonly reports: ReportsService) {}

  @Get('reports/dashboard')
  @RequirePermissions('reports.view')
  dashboard(@CurrentAuth() auth: AuthContext, @Query() q: DashboardQuery) {
    return this.reports.dashboard(auth, q);
  }

  @Get('reports/sales')
  @RequirePermissions('reports.view')
  async sales(
    @CurrentAuth() auth: AuthContext,
    @Query() q: SalesReportQuery,
    @Res({ passthrough: true }) res: Response,
  ) {
    return out(res, `ventes-${q.groupBy ?? 'day'}`, q.format, await this.reports.sales(auth, q));
  }

  @Get('reports/returns')
  @RequirePermissions('reports.view')
  async returns(
    @CurrentAuth() auth: AuthContext,
    @Query() q: PeriodQuery,
    @Res({ passthrough: true }) res: Response,
  ) {
    return out(res, 'retours', q.format, await this.reports.returns(auth, q));
  }

  @Get('reports/stock')
  @RequirePermissions('reports.view')
  async stock(
    @CurrentAuth() auth: AuthContext,
    @Query() q: StockReportQuery,
    @Res({ passthrough: true }) res: Response,
  ) {
    return out(res, 'stock', q.format, await this.reports.stock(auth, q));
  }

  @Get('reports/purchases')
  @RequirePermissions('reports.view')
  async purchases(
    @CurrentAuth() auth: AuthContext,
    @Query() q: PurchasesReportQuery,
    @Res({ passthrough: true }) res: Response,
  ) {
    return out(
      res,
      `achats-${q.groupBy ?? 'day'}`,
      q.format,
      await this.reports.purchases(auth, q),
    );
  }

  @Get('reports/expenses')
  @RequirePermissions('reports.view')
  async expenses(
    @CurrentAuth() auth: AuthContext,
    @Query() q: ExpensesReportQuery,
    @Res({ passthrough: true }) res: Response,
  ) {
    return out(
      res,
      `depenses-${q.groupBy ?? 'category'}`,
      q.format,
      await this.reports.expenses(auth, q),
    );
  }

  @Get('reports/debts')
  @RequirePermissions('reports.view')
  async debts(
    @CurrentAuth() auth: AuthContext,
    @Query() q: DebtsReportQuery,
    @Res({ passthrough: true }) res: Response,
  ) {
    return out(
      res,
      `creances-dettes-${q.kind ?? 'customers'}`,
      q.format,
      await this.reports.debts(auth, q),
    );
  }

  @Get('reports/aged-debts')
  @RequirePermissions('reports.view')
  async agedDebts(
    @CurrentAuth() auth: AuthContext,
    @Query() q: AgedDebtsQuery,
    @Res({ passthrough: true }) res: Response,
  ) {
    return out(
      res,
      `balance-agee-${q.kind ?? 'customers'}`,
      q.format,
      await this.reports.agedDebts(auth, q),
    );
  }

  @Get('reports/cash-sessions')
  @RequirePermissions('reports.view')
  async cashSessions(
    @CurrentAuth() auth: AuthContext,
    @Query() q: PeriodQuery,
    @Res({ passthrough: true }) res: Response,
  ) {
    return out(res, 'sessions-de-caisse', q.format, await this.reports.cashSessions(auth, q));
  }

  @Get('notifications')
  @RequirePermissions('reports.view')
  @Header('Cache-Control', 'no-store')
  notifications(@CurrentAuth() auth: AuthContext) {
    return this.reports.notifications(auth);
  }
}
