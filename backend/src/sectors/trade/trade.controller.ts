import {
  Body,
  Controller,
  Get,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Put,
  Query,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../../auth/decorators';
import { RequireModule } from '../../licensing/require-module';
import {
  CreateSaleUnitDto,
  SaleUnitQuery,
  SetMeasureDto,
  SetPriceGroupDto,
  SetPriceTiersDto,
  UpdateSaleUnitDto,
} from '../sector.dto';
import { TradeService } from './trade.service';

/** Conditionnements : communs à la quincaillerie (boîte de vis) et au grossiste (carton). */
@ApiTags('extension: conditionnements')
@ApiBearerAuth()
@RequireModule('hardware', 'wholesale')
@Controller('sale-units')
export class SaleUnitsController {
  constructor(private readonly trade: TradeService) {}

  @Get()
  @RequirePermissions('products.view')
  list(@CurrentAuth() auth: AuthContext, @Query() q: SaleUnitQuery) {
    return this.trade.units(auth, q.variantId);
  }

  @Post()
  @RequirePermissions('products.edit')
  create(@CurrentAuth() auth: AuthContext, @Body() dto: CreateSaleUnitDto) {
    return this.trade.createUnit(auth, dto);
  }

  @Patch(':id')
  @RequirePermissions('products.edit')
  update(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateSaleUnitDto,
  ) {
    return this.trade.updateUnit(auth, id, dto);
  }
}

@ApiTags('extension: quincaillerie')
@ApiBearerAuth()
@RequireModule('hardware')
@Controller('hardware')
export class HardwareController {
  constructor(private readonly trade: TradeService) {}

  @Put('products/:id/measure')
  @RequirePermissions('products.edit')
  measure(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetMeasureDto,
  ) {
    return this.trade.setMeasure(auth, id, dto.kind);
  }
}

@ApiTags('extension: grossiste')
@ApiBearerAuth()
@RequireModule('wholesale')
@Controller('wholesale')
export class WholesaleController {
  constructor(private readonly trade: TradeService) {}

  @Get('variants/:id/tiers')
  @RequirePermissions('products.view')
  tiers(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.trade.tiers(auth, id);
  }

  @Put('variants/:id/tiers')
  @RequirePermissions('products.edit_price')
  setTiers(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetPriceTiersDto,
  ) {
    return this.trade.setTiers(auth, id, dto);
  }

  @Put('customers/:id/price-group')
  @RequirePermissions('customers.manage', 'products.edit_price')
  priceGroup(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetPriceGroupDto,
  ) {
    return this.trade.setPriceGroup(auth, id, dto);
  }
}
