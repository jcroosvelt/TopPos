import { Module } from '@nestjs/common';
import { StockModule } from '../stock/stock.module';
import { CashService } from './cash.service';
import { SalesController } from './sales.controller';
import { SalesService } from './sales.service';

@Module({
  imports: [StockModule],
  controllers: [SalesController],
  providers: [SalesService, CashService],
  exports: [SalesService, CashService],
})
export class SalesModule {}
