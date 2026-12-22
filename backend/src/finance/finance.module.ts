import { Module } from '@nestjs/common';
import { ExchangeRatesModule } from '../exchange-rates/exchange-rates.module';
import { FinanceController } from './finance.controller';
import { FinanceService } from './finance.service';

@Module({
  imports: [ExchangeRatesModule],
  controllers: [FinanceController],
  providers: [FinanceService],
})
export class FinanceModule {}
