import { Module } from '@nestjs/common';
import { ExchangeRatesModule } from '../exchange-rates/exchange-rates.module';
import { LoyaltyModule } from '../loyalty/loyalty.module';
import { StockModule } from '../stock/stock.module';
import { CashService } from './cash.service';
import { SalesController } from './sales.controller';
import { SalesService } from './sales.service';

@Module({
  imports: [StockModule, LoyaltyModule, ExchangeRatesModule],
  controllers: [SalesController],
  providers: [SalesService, CashService],
  exports: [SalesService, CashService],
})
export class SalesModule {}
