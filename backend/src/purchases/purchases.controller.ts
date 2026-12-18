import { Body, Controller, Get, Headers, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { PageQuery } from '../common/pagination';
import { CreatePurchaseDto, PayPurchaseDto, PurchaseListQuery } from './dto/purchases.dto';
import { PurchasesService } from './purchases.service';

@ApiTags('purchases')
@ApiBearerAuth()
@Controller()
export class PurchasesController {
  constructor(private readonly purchases: PurchasesService) {}

  @Get('purchases')
  @RequirePermissions('purchases.manage')
  list(@CurrentAuth() auth: AuthContext, @Query() q: PurchaseListQuery) {
    return this.purchases.list(auth, q);
  }

  @Post('purchases')
  @RequirePermissions('purchases.manage')
  create(
    @CurrentAuth() auth: AuthContext,
    @Body() dto: CreatePurchaseDto,
    @Headers('idempotency-key') key?: string,
  ) {
    return this.purchases.create(auth, dto, key);
  }

  @Get('purchases/:id')
  @RequirePermissions('purchases.manage')
  get(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.purchases.get(auth, id);
  }

  @Post('purchases/:id/payments')
  @RequirePermissions('purchases.manage')
  pay(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: PayPurchaseDto,
    @Headers('idempotency-key') key?: string,
  ) {
    return this.purchases.payLater(auth, id, dto, key);
  }

  @Get('supplier-balances')
  @RequirePermissions('purchases.manage')
  balances(@CurrentAuth() auth: AuthContext) {
    return this.purchases.supplierBalances(auth);
  }

  @Get('suppliers/:id/ledger')
  @RequirePermissions('purchases.manage')
  ledger(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Query() q: PageQuery,
  ) {
    return this.purchases.supplierLedger(auth, id, q);
  }
}
