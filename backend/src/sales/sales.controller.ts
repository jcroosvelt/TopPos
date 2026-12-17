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
  Res,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Response } from 'express';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { CashService } from './cash.service';
import {
  CashMovementDto,
  CloseSessionDto,
  CreatePaymentMethodDto,
  CreateReturnDto,
  CreateSaleDto,
  CurrentSessionQuery,
  OpenSessionDto,
  SaleListQuery,
  SessionListQuery,
  UpdatePaymentMethodDto,
  VoidSaleDto,
} from './dto/sales.dto';
import { SalesService } from './sales.service';

@ApiTags('sales')
@ApiBearerAuth()
@Controller()
export class SalesController {
  constructor(
    private readonly sales: SalesService,
    private readonly cash: CashService,
  ) {}

  // ── Moyens de paiement ──
  @Get('payment-methods')
  @RequirePermissions('sales.view')
  methods(@CurrentAuth() auth: AuthContext) {
    return this.cash.listMethods(auth);
  }

  @Post('payment-methods')
  @RequirePermissions('settings.manage')
  createMethod(@CurrentAuth() auth: AuthContext, @Body() dto: CreatePaymentMethodDto) {
    return this.cash.createMethod(auth, dto);
  }

  @Patch('payment-methods/:id')
  @RequirePermissions('settings.manage')
  updateMethod(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdatePaymentMethodDto,
  ) {
    return this.cash.updateMethod(auth, id, dto);
  }

  // ── Sessions de caisse ──
  @Post('cash-sessions')
  @RequirePermissions('cash.manage')
  open(@CurrentAuth() auth: AuthContext, @Body() dto: OpenSessionDto) {
    return this.cash.open(auth, dto);
  }

  @Get('cash-sessions/current')
  @RequirePermissions('cash.manage')
  current(@CurrentAuth() auth: AuthContext, @Query() q: CurrentSessionQuery) {
    return this.cash.current(auth, q.branchId);
  }

  @Get('cash-sessions')
  @RequirePermissions('cash.manage')
  listSessions(@CurrentAuth() auth: AuthContext, @Query() q: SessionListQuery) {
    return this.cash.list(auth, q);
  }

  @Get('cash-sessions/:id')
  @RequirePermissions('cash.manage')
  report(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.cash.report(auth, id);
  }

  @Post('cash-sessions/:id/movements')
  @RequirePermissions('cash.manage')
  movement(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: CashMovementDto,
  ) {
    return this.cash.addMovement(auth, id, dto);
  }

  @Post('cash-sessions/:id/close')
  @RequirePermissions('cash.manage')
  close(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: CloseSessionDto,
  ) {
    return this.cash.close(auth, id, dto);
  }

  // ── Ventes ──
  /** `Idempotency-Key` obligatoire : 201 à la création, 200 si la vente existe déjà. */
  @Post('sales')
  @RequirePermissions('sales.create')
  async create(
    @CurrentAuth() auth: AuthContext,
    @Body() dto: CreateSaleDto,
    @Headers('idempotency-key') key: string | undefined,
    @Res({ passthrough: true }) res: Response,
  ) {
    const sale = await this.sales.create(auth, dto, key);
    res.status(sale.replayed ? 200 : 201);
    return sale;
  }

  @Get('sales')
  @RequirePermissions('sales.view')
  list(@CurrentAuth() auth: AuthContext, @Query() q: SaleListQuery) {
    return this.sales.list(auth, q);
  }

  @Get('sales/:id')
  @RequirePermissions('sales.view')
  get(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.sales.get(auth, id);
  }

  @Post('sales/:id/void')
  @RequirePermissions('sales.cancel')
  voidSale(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: VoidSaleDto,
  ) {
    return this.sales.voidSale(auth, id, dto);
  }

  @Post('sales/:id/returns')
  @RequirePermissions('sales.refund')
  async createReturn(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: CreateReturnDto,
    @Headers('idempotency-key') key: string | undefined,
    @Res({ passthrough: true }) res: Response,
  ) {
    const ret = await this.sales.createReturn(auth, id, dto, key);
    res.status(ret.replayed ? 200 : 201);
    return ret;
  }
}
