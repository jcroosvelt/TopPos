import {
  Body,
  Controller,
  Get,
  Headers,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Query,
  Res,
} from '@nestjs/common';
import { ApiBearerAuth, ApiHeader, ApiTags } from '@nestjs/swagger';
import type { Response } from 'express';
import type { AuthContext } from '../../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../../auth/decorators';
import { RequireModule } from '../../licensing/require-module';
import {
  AddOrderItemsDto,
  BillOrderDto,
  CancelDto,
  CreateTableDto,
  MoveOrderDto,
  OpenOrderDto,
  OrderListQuery,
  SectorBranchQuery,
  TicketQuery,
  TicketStatusDto,
  UpdateTableDto,
} from '../sector.dto';
import { RestaurantService } from './restaurant.service';

@ApiTags('extension: restaurant')
@ApiBearerAuth()
@RequireModule('restaurant')
@Controller('restaurant')
export class RestaurantController {
  constructor(private readonly restaurant: RestaurantService) {}

  @Get('tables')
  @RequirePermissions('sales.create')
  tables(@CurrentAuth() auth: AuthContext, @Query() q: SectorBranchQuery) {
    return this.restaurant.tables(auth, q.branchId);
  }

  @Post('tables')
  @RequirePermissions('settings.manage')
  createTable(@CurrentAuth() auth: AuthContext, @Body() dto: CreateTableDto) {
    return this.restaurant.createTable(auth, dto);
  }

  @Patch('tables/:id')
  @RequirePermissions('settings.manage')
  updateTable(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateTableDto,
  ) {
    return this.restaurant.updateTable(auth, id, dto);
  }

  @Get('orders')
  @RequirePermissions('sales.create')
  orders(@CurrentAuth() auth: AuthContext, @Query() q: OrderListQuery) {
    return this.restaurant.list(auth, q);
  }

  @Post('orders')
  @RequirePermissions('sales.create')
  open(@CurrentAuth() auth: AuthContext, @Body() dto: OpenOrderDto) {
    return this.restaurant.open(auth, dto);
  }

  @Get('orders/:id')
  @RequirePermissions('sales.create')
  order(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.restaurant.get(auth, id);
  }

  @Post('orders/:id/items')
  @HttpCode(200)
  @RequirePermissions('sales.create')
  add(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: AddOrderItemsDto,
  ) {
    return this.restaurant.addItems(auth, id, dto);
  }

  @Post('orders/:id/items/:itemId/cancel')
  @HttpCode(200)
  @RequirePermissions('sales.create')
  cancelItem(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Param('itemId', ParseUUIDPipe) itemId: string,
    @Body() dto: CancelDto,
  ) {
    return this.restaurant.cancelItem(auth, id, itemId, dto.reason);
  }

  @Post('orders/:id/send')
  @HttpCode(200)
  @RequirePermissions('sales.create')
  send(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.restaurant.send(auth, id);
  }

  @Post('orders/:id/move')
  @HttpCode(200)
  @RequirePermissions('sales.create')
  move(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: MoveOrderDto,
  ) {
    return this.restaurant.move(auth, id, dto);
  }

  @Post('orders/:id/cancel')
  @HttpCode(200)
  @RequirePermissions('sales.create')
  cancel(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: CancelDto,
  ) {
    return this.restaurant.cancel(auth, id, dto.reason);
  }

  /** `Idempotency-Key` obligatoire : 201 à la création, 200 si l'addition existe déjà. */
  @Post('orders/:id/bills')
  @ApiHeader({ name: 'Idempotency-Key', required: true })
  @RequirePermissions('sales.create')
  async bill(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Headers('idempotency-key') key: string | undefined,
    @Body() dto: BillOrderDto,
    @Res({ passthrough: true }) res: Response,
  ) {
    const r = await this.restaurant.bill(auth, id, dto, key);
    res.status(r.replayed ? 200 : 201);
    return r;
  }

  @Get('kitchen')
  @RequirePermissions('kitchen.manage')
  kitchen(@CurrentAuth() auth: AuthContext, @Query() q: TicketQuery) {
    return this.restaurant.tickets(auth, q.branchId);
  }

  @Patch('kitchen/:id')
  @RequirePermissions('kitchen.manage')
  ticket(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: TicketStatusDto,
  ) {
    return this.restaurant.setTicketStatus(auth, id, dto);
  }
}
