import { Body, Controller, Get, Param, ParseUUIDPipe, Patch, Put, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../../auth/decorators';
import { RequireModule } from '../../licensing/require-module';
import { LotListQuery, LotTrackingDto, UpdateLotDto } from '../sector.dto';
import { PharmacyService } from './pharmacy.service';

@ApiTags('extension: pharmacie')
@ApiBearerAuth()
@RequireModule('pharmacy')
@Controller('pharmacy')
export class PharmacyController {
  constructor(private readonly pharmacy: PharmacyService) {}

  @Get('lots')
  @RequirePermissions('inventory.view')
  list(@CurrentAuth() auth: AuthContext, @Query() q: LotListQuery) {
    return this.pharmacy.list(auth, q);
  }

  @Get('lots/:id/trace')
  @RequirePermissions('inventory.view')
  trace(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.pharmacy.trace(auth, id);
  }

  @Patch('lots/:id')
  @RequirePermissions('inventory.adjust')
  update(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateLotDto,
  ) {
    return this.pharmacy.update(auth, id, dto);
  }

  @Put('products/:id/lot-tracking')
  @RequirePermissions('products.edit', 'inventory.adjust')
  tracking(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: LotTrackingDto,
  ) {
    return this.pharmacy.setTracking(auth, id, dto.enabled);
  }
}
