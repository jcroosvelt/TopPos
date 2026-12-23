import { Body, Controller, Get, Param, ParseUUIDPipe, Post, Put, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../../auth/decorators';
import { RequireModule } from '../../licensing/require-module';
import { MatrixQuery, SetVariantOptionsDto, VariantMatrixDto } from '../sector.dto';
import { BoutiqueService } from './boutique.service';

@ApiTags('extension: boutique')
@ApiBearerAuth()
@RequireModule('boutique')
@Controller('boutique')
export class BoutiqueController {
  constructor(private readonly boutique: BoutiqueService) {}

  @Get('products/:id/matrix')
  @RequirePermissions('products.view')
  matrix(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Query() q: MatrixQuery,
  ) {
    return this.boutique.matrix(auth, id, q.branchId);
  }

  @Post('products/:id/matrix')
  @RequirePermissions('products.create')
  generate(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: VariantMatrixDto,
  ) {
    return this.boutique.generate(auth, id, dto);
  }

  @Put('variants/:id/options')
  @RequirePermissions('products.edit')
  setOptions(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetVariantOptionsDto,
  ) {
    return this.boutique.setOptions(auth, id, dto);
  }
}
