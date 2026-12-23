import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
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
  AisleProductsDto,
  CreateAisleDto,
  SectorBranchQuery,
  SetPluDto,
  SetScaleFormatsDto,
  UpdateAisleDto,
} from '../sector.dto';
import { SupermarketService } from './supermarket.service';

@ApiTags('extension: supermarché')
@ApiBearerAuth()
@RequireModule('supermarket')
@Controller('supermarket')
export class SupermarketController {
  constructor(private readonly market: SupermarketService) {}

  @Get('aisles')
  @RequirePermissions('products.view')
  aisles(@CurrentAuth() auth: AuthContext, @Query() q: SectorBranchQuery) {
    return this.market.aisles(auth, q.branchId);
  }

  @Post('aisles')
  @RequirePermissions('products.edit')
  create(@CurrentAuth() auth: AuthContext, @Body() dto: CreateAisleDto) {
    return this.market.createAisle(auth, dto);
  }

  @Patch('aisles/:id')
  @RequirePermissions('products.edit')
  update(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateAisleDto,
  ) {
    return this.market.updateAisle(auth, id, dto);
  }

  @Put('aisles/:id/products')
  @RequirePermissions('products.edit')
  place(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: AisleProductsDto,
  ) {
    return this.market.placeProducts(auth, id, dto);
  }

  @Delete('aisles/:id/products/:productId')
  @HttpCode(204)
  @RequirePermissions('products.edit')
  remove(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Param('productId', ParseUUIDPipe) productId: string,
  ) {
    return this.market.removeProduct(auth, id, productId);
  }

  @Get('scale')
  @RequirePermissions('products.view')
  scale(@CurrentAuth() auth: AuthContext) {
    return this.market.scaleSettings(auth);
  }

  @Put('scale/formats')
  @RequirePermissions('settings.manage')
  formats(@CurrentAuth() auth: AuthContext, @Body() dto: SetScaleFormatsDto) {
    return this.market.setFormats(auth, dto);
  }

  @Put('variants/:id/plu')
  @RequirePermissions('products.edit')
  plu(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetPluDto,
  ) {
    return this.market.setPlu(auth, id, dto.code);
  }

  @Get('scan/:code')
  @RequirePermissions('products.view')
  scan(@CurrentAuth() auth: AuthContext, @Param('code') code: string) {
    return this.market.scan(auth, code);
  }
}
