import { Body, Controller, Get, Post, Query } from '@nestjs/common';
import { RequireModule } from '../licensing/require-module';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { CreateRateDto, RateHistoryQuery } from './dto/exchange-rates.dto';
import { ExchangeRatesService } from './exchange-rates.service';

@ApiTags('exchange-rates')
@ApiBearerAuth()
@RequireModule('multi_currency')
@Controller('exchange-rates')
export class ExchangeRatesController {
  constructor(private readonly rates: ExchangeRatesService) {}

  @Get()
  @RequirePermissions('sales.create')
  latest(@CurrentAuth() auth: AuthContext) {
    return this.rates.latest(auth);
  }

  @Get('history')
  @RequirePermissions('settings.manage')
  history(@CurrentAuth() auth: AuthContext, @Query() q: RateHistoryQuery) {
    return this.rates.history(auth, q);
  }

  @Post()
  @RequirePermissions('settings.manage')
  create(@CurrentAuth() auth: AuthContext, @Body() dto: CreateRateDto) {
    return this.rates.create(auth, dto);
  }
}
