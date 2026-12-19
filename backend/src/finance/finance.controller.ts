import {
  Body,
  Controller,
  Get,
  Headers,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Query,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { PageQuery } from '../common/pagination';
import {
  CreateAccountDto,
  CreateCategoryDto,
  CreateExpenseDto,
  CreateTransferDto,
  ExpenseListQuery,
  SummaryQuery,
  UpdateAccountDto,
  UpdateCategoryDto,
  VoidExpenseDto,
} from './dto/finance.dto';
import { FinanceService } from './finance.service';

@ApiTags('finance')
@ApiBearerAuth()
@Controller()
export class FinanceController {
  constructor(private readonly finance: FinanceService) {}

  @Get('finance/accounts')
  @RequirePermissions('reports.view')
  accounts(@CurrentAuth() auth: AuthContext) {
    return this.finance.listAccounts(auth);
  }

  @Post('finance/accounts')
  @RequirePermissions('expenses.manage')
  createAccount(@CurrentAuth() auth: AuthContext, @Body() dto: CreateAccountDto) {
    return this.finance.createAccount(auth, dto);
  }

  @Patch('finance/accounts/:id')
  @RequirePermissions('expenses.manage')
  updateAccount(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateAccountDto,
  ) {
    return this.finance.updateAccount(auth, id, dto);
  }

  @Post('finance/transfers')
  @RequirePermissions('expenses.manage')
  transfer(
    @CurrentAuth() auth: AuthContext,
    @Body() dto: CreateTransferDto,
    @Headers('idempotency-key') key?: string,
  ) {
    return this.finance.transfer(auth, dto, key);
  }

  @Get('finance/transfers')
  @RequirePermissions('reports.view')
  transfers(@CurrentAuth() auth: AuthContext, @Query() q: PageQuery) {
    return this.finance.listTransfers(auth, q);
  }

  @Get('finance/summary')
  @RequirePermissions('reports.view')
  summary(@CurrentAuth() auth: AuthContext, @Query() q: SummaryQuery) {
    return this.finance.summary(auth, q);
  }

  @Get('expense-categories')
  @RequirePermissions('expenses.manage')
  categories(@CurrentAuth() auth: AuthContext) {
    return this.finance.listCategories(auth);
  }

  @Post('expense-categories')
  @RequirePermissions('expenses.manage')
  createCategory(@CurrentAuth() auth: AuthContext, @Body() dto: CreateCategoryDto) {
    return this.finance.createCategory(auth, dto);
  }

  @Patch('expense-categories/:id')
  @RequirePermissions('expenses.manage')
  updateCategory(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateCategoryDto,
  ) {
    return this.finance.updateCategory(auth, id, dto);
  }

  @Get('expenses')
  @RequirePermissions('expenses.manage')
  expenses(@CurrentAuth() auth: AuthContext, @Query() q: ExpenseListQuery) {
    return this.finance.listExpenses(auth, q);
  }

  @Post('expenses')
  @RequirePermissions('expenses.manage')
  createExpense(
    @CurrentAuth() auth: AuthContext,
    @Body() dto: CreateExpenseDto,
    @Headers('idempotency-key') key?: string,
  ) {
    return this.finance.createExpense(auth, dto, key);
  }

  @Post('expenses/:id/void')
  @RequirePermissions('expenses.manage')
  voidExpense(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: VoidExpenseDto,
  ) {
    return this.finance.voidExpense(auth, id, dto);
  }
}
