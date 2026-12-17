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
  Query,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import {
  AddBarcodeDto,
  CreateProductDto,
  LookupQuery,
  ProductListQuery,
  UpdateProductDto,
  UpdateVariantDto,
  VariantInputDto,
} from './dto/products.dto';
import { ProductsService } from './products.service';

@ApiTags('products')
@ApiBearerAuth()
@Controller()
export class ProductsController {
  constructor(private readonly products: ProductsService) {}

  @Get('products')
  @RequirePermissions('products.view')
  list(@CurrentAuth() auth: AuthContext, @Query() query: ProductListQuery) {
    return this.products.list(auth, query);
  }

  @Get('products/:id')
  @RequirePermissions('products.view')
  get(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.products.get(auth, id);
  }

  @Post('products')
  @RequirePermissions('products.create')
  create(@CurrentAuth() auth: AuthContext, @Body() dto: CreateProductDto) {
    return this.products.create(auth, dto);
  }

  @Patch('products/:id')
  @RequirePermissions('products.edit')
  update(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateProductDto,
  ) {
    return this.products.update(auth, id, dto);
  }

  @Post('products/:id/variants')
  @RequirePermissions('products.create')
  addVariant(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: VariantInputDto,
  ) {
    return this.products.addVariant(auth, id, dto);
  }

  /** Scan en caisse : correspondance exacte code-barres ou SKU. */
  @Get('variants/lookup')
  @RequirePermissions('products.view')
  lookup(@CurrentAuth() auth: AuthContext, @Query() query: LookupQuery) {
    return this.products.lookup(auth, query.code);
  }

  /** Les champs de prix exigent en plus `products.edit_price` (vérifié dans le service). */
  @Patch('variants/:id')
  @RequirePermissions('products.edit')
  updateVariant(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateVariantDto,
  ) {
    return this.products.updateVariant(auth, id, dto);
  }

  @Post('variants/:id/barcodes')
  @RequirePermissions('products.edit')
  addBarcode(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: AddBarcodeDto,
  ) {
    return this.products.addBarcode(auth, id, dto);
  }

  @Delete('variants/:id/barcodes/:barcodeId')
  @HttpCode(204)
  @RequirePermissions('products.edit')
  async removeBarcode(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Param('barcodeId', ParseUUIDPipe) barcodeId: string,
  ): Promise<void> {
    await this.products.removeBarcode(auth, id, barcodeId);
  }
}
