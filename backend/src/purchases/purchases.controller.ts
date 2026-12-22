import { Body, Controller, Get, Headers, Param, ParseUUIDPipe, Post, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { RequireModule } from '../licensing/require-module';
import { PageQuery } from '../common/pagination';
import {
  CreatePurchaseDto,
  CreatePurchaseReturnDto,
  PayPurchaseDto,
  CreatePurchaseOrderDto,
  PurchaseListQuery,
  PurchaseOrderListQuery,
  ReceivePurchaseOrderDto,
  VoidPurchaseDto,
} from './dto/purchases.dto';
import { PurchaseOrdersService } from './purchase-orders.service';
import { PurchasesService } from './purchases.service';

@ApiTags('purchases')
@ApiBearerAuth()
@Controller()
export class PurchasesController {
  constructor(
    private readonly purchases: PurchasesService,
    private readonly orders: PurchaseOrdersService,
  ) {}

  @Get('purchase-orders')
  @RequireModule('purchase_orders')
  @RequirePermissions('purchases.manage')
  listOrders(@CurrentAuth() auth: AuthContext, @Query() q: PurchaseOrderListQuery) {
    return this.orders.list(auth, q);
  }

  @Post('purchase-orders')
  @RequireModule('purchase_orders')
  @RequirePermissions('purchases.manage')
  createOrder(
    @CurrentAuth() auth: AuthContext,
    @Body() dto: CreatePurchaseOrderDto,
    @Headers('idempotency-key') key?: string,
  ) {
    return this.orders.create(auth, dto, key);
  }

  @Get('purchase-orders/:id')
  @RequireModule('purchase_orders')
  @RequirePermissions('purchases.manage')
  getOrder(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.orders.get(auth, id);
  }

  @Post('purchase-orders/:id/send')
  @RequireModule('purchase_orders')
  @RequirePermissions('purchases.manage')
  sendOrder(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.orders.send(auth, id);
  }

  @Post('purchase-orders/:id/cancel')
  @RequireModule('purchase_orders')
  @RequirePermissions('purchases.manage')
  cancelOrder(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.orders.cancel(auth, id);
  }

  @Post('purchase-orders/:id/receive')
  @RequireModule('purchase_orders')
  @RequirePermissions('purchases.manage')
  receiveOrder(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: ReceivePurchaseOrderDto,
    @Headers('idempotency-key') key?: string,
  ) {
    return this.orders.receive(auth, id, dto, key);
  }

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

  @Post('purchases/:id/returns')
  @RequirePermissions('purchases.manage')
  returnGoods(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: CreatePurchaseReturnDto,
    @Headers('idempotency-key') key?: string,
  ) {
    return this.purchases.createReturn(auth, id, dto, key);
  }

  @Post('purchases/:id/void')
  @RequirePermissions('purchases.manage')
  voidPurchase(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: VoidPurchaseDto,
    @Headers('idempotency-key') key?: string,
  ) {
    return this.purchases.voidPurchase(auth, id, dto, key);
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
