import { Body, Controller, Get, Param, ParseUUIDPipe, Patch, Post } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import {
  CreateBrandDto,
  CreateCategoryDto,
  CreateSupplierDto,
  CreateUnitDto,
  UpdateBrandDto,
  UpdateCategoryDto,
  UpdateSupplierDto,
  UpdateUnitDto,
} from './dto/reference.dto';
import { ReferenceService } from './reference.service';

@ApiTags('catalog')
@ApiBearerAuth()
@Controller()
export class ReferenceController {
  constructor(private readonly ref: ReferenceService) {}

  @Get('units')
  @RequirePermissions('products.view')
  units(@CurrentAuth() a: AuthContext) {
    return this.ref.listUnits(a);
  }
  @Post('units')
  @RequirePermissions('products.edit')
  createUnit(@CurrentAuth() a: AuthContext, @Body() d: CreateUnitDto) {
    return this.ref.createUnit(a, d);
  }
  @Patch('units/:id')
  @RequirePermissions('products.edit')
  updateUnit(
    @CurrentAuth() a: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() d: UpdateUnitDto,
  ) {
    return this.ref.updateUnit(a, id, d);
  }

  @Get('categories')
  @RequirePermissions('products.view')
  categories(@CurrentAuth() a: AuthContext) {
    return this.ref.listCategories(a);
  }
  @Post('categories')
  @RequirePermissions('products.edit')
  createCategory(@CurrentAuth() a: AuthContext, @Body() d: CreateCategoryDto) {
    return this.ref.createCategory(a, d);
  }
  @Patch('categories/:id')
  @RequirePermissions('products.edit')
  updateCategory(
    @CurrentAuth() a: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() d: UpdateCategoryDto,
  ) {
    return this.ref.updateCategory(a, id, d);
  }

  @Get('brands')
  @RequirePermissions('products.view')
  brands(@CurrentAuth() a: AuthContext) {
    return this.ref.listBrands(a);
  }
  @Post('brands')
  @RequirePermissions('products.edit')
  createBrand(@CurrentAuth() a: AuthContext, @Body() d: CreateBrandDto) {
    return this.ref.createBrand(a, d);
  }
  @Patch('brands/:id')
  @RequirePermissions('products.edit')
  updateBrand(
    @CurrentAuth() a: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() d: UpdateBrandDto,
  ) {
    return this.ref.updateBrand(a, id, d);
  }

  @Get('suppliers')
  @RequirePermissions('products.view')
  suppliers(@CurrentAuth() a: AuthContext) {
    return this.ref.listSuppliers(a);
  }
  @Post('suppliers')
  @RequirePermissions('purchases.manage')
  createSupplier(@CurrentAuth() a: AuthContext, @Body() d: CreateSupplierDto) {
    return this.ref.createSupplier(a, d);
  }
  @Patch('suppliers/:id')
  @RequirePermissions('purchases.manage')
  updateSupplier(
    @CurrentAuth() a: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() d: UpdateSupplierDto,
  ) {
    return this.ref.updateSupplier(a, id, d);
  }
}
