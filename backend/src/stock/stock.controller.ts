import {
  Body,
  Controller,
  Get,
  Headers,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Post,
  Put,
  Query,
  Res,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { Response } from 'express';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { CountsService } from './counts.service';
import {
  BalanceQuery,
  BranchQuery,
  CountListQuery,
  CreateMovementDto,
  MovementListQuery,
  OpenCountDto,
  SetCountItemsDto,
} from './dto/stock.dto';
import { CreateTransferDto, TransferListQuery } from './dto/transfers.dto';
import { StockService } from './stock.service';
import { TransfersService } from './transfers.service';

@ApiTags('stock')
@ApiBearerAuth()
@Controller()
export class StockController {
  constructor(
    private readonly stock: StockService,
    private readonly counts: CountsService,
    private readonly transfers: TransfersService,
  ) {}

  @Post('stock-transfers')
  @RequirePermissions('inventory.adjust')
  createTransfer(
    @CurrentAuth() auth: AuthContext,
    @Body() dto: CreateTransferDto,
    @Headers('idempotency-key') key?: string,
  ) {
    return this.transfers.create(auth, dto, key);
  }

  @Get('stock-transfers')
  @RequirePermissions('inventory.view')
  listTransfers(@CurrentAuth() auth: AuthContext, @Query() q: TransferListQuery) {
    return this.transfers.list(auth, q);
  }

  @Get('stock-transfers/:id')
  @RequirePermissions('inventory.view')
  getTransfer(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.transfers.get(auth, id);
  }

  /**
   * Rejouable via l'en-tête `Idempotency-Key` : 201 à la création, 200 si la même clé a déjà produit
   * ce mouvement (aucun second effet).
   */
  @Post('stock/movements')
  @RequirePermissions('inventory.adjust')
  async createMovement(
    @CurrentAuth() auth: AuthContext,
    @Body() dto: CreateMovementDto,
    @Headers('idempotency-key') key: string | undefined,
    @Res({ passthrough: true }) res: Response,
  ) {
    const result = await this.stock.createMovement(auth, dto, key);
    res.status(result.replayed ? 200 : 201);
    return result;
  }

  @Get('stock/movements')
  @RequirePermissions('inventory.view')
  movements(@CurrentAuth() auth: AuthContext, @Query() q: MovementListQuery) {
    return this.stock.movements(auth, q);
  }

  @Get('stock/balances')
  @RequirePermissions('inventory.view')
  balances(@CurrentAuth() auth: AuthContext, @Query() q: BalanceQuery) {
    return this.stock.balances(auth, q);
  }

  @Get('stock/alerts')
  @RequirePermissions('inventory.view')
  alerts(@CurrentAuth() auth: AuthContext, @Query() q: BranchQuery) {
    return this.stock.alerts(auth, q.branchId);
  }

  @Get('stock/valuation')
  @RequirePermissions('inventory.view', 'reports.view')
  valuation(@CurrentAuth() auth: AuthContext, @Query() q: BranchQuery) {
    return this.stock.valuation(auth, q.branchId);
  }

  @Get('stock/reconciliation')
  @RequirePermissions('inventory.view')
  reconciliation(@CurrentAuth() auth: AuthContext, @Query() q: BranchQuery) {
    return this.stock.reconciliation(auth, q.branchId);
  }

  @Post('stock-counts')
  @RequirePermissions('inventory.adjust')
  openCount(@CurrentAuth() auth: AuthContext, @Body() dto: OpenCountDto) {
    return this.counts.open(auth, dto);
  }

  @Get('stock-counts')
  @RequirePermissions('inventory.view')
  listCounts(@CurrentAuth() auth: AuthContext, @Query() q: CountListQuery) {
    return this.counts.list(auth, q);
  }

  @Get('stock-counts/:id')
  @RequirePermissions('inventory.view')
  getCount(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.counts.get(auth, id);
  }

  @Put('stock-counts/:id/items')
  @RequirePermissions('inventory.adjust')
  setItems(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetCountItemsDto,
  ) {
    return this.counts.setItems(auth, id, dto);
  }

  @Post('stock-counts/:id/close')
  @HttpCode(200)
  @RequirePermissions('inventory.adjust')
  closeCount(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.counts.close(auth, id);
  }

  @Post('stock-counts/:id/cancel')
  @HttpCode(200)
  @RequirePermissions('inventory.adjust')
  cancelCount(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.counts.cancel(auth, id);
  }
}
