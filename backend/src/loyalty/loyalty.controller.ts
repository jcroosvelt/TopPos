import { Body, Controller, Get, Param, ParseUUIDPipe, Post, Put, Query } from '@nestjs/common';
import { RequireModule } from '../licensing/require-module';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { AdjustPointsDto, LoyaltyHistoryQuery, UpdateProgramDto } from './dto/loyalty.dto';
import { LoyaltyService } from './loyalty.service';

@ApiTags('loyalty')
@ApiBearerAuth()
@RequireModule('loyalty')
@Controller()
export class LoyaltyController {
  constructor(private readonly loyalty: LoyaltyService) {}

  @Get('loyalty/program')
  @RequirePermissions('customers.view')
  program(@CurrentAuth() auth: AuthContext) {
    return this.loyalty.getProgram(auth);
  }

  @Put('loyalty/program')
  @RequirePermissions('settings.manage')
  updateProgram(@CurrentAuth() auth: AuthContext, @Body() dto: UpdateProgramDto) {
    return this.loyalty.updateProgram(auth, dto);
  }

  @Get('customers/:id/loyalty')
  @RequirePermissions('customers.view')
  customer(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Query() q: LoyaltyHistoryQuery,
  ) {
    return this.loyalty.customer(auth, id, q);
  }

  @Post('customers/:id/loyalty/adjust')
  @RequirePermissions('customers.manage')
  adjust(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: AdjustPointsDto,
  ) {
    return this.loyalty.adjust(auth, id, dto);
  }
}
