import { Module } from '@nestjs/common';
import { ExchangeRatesModule } from '../exchange-rates/exchange-rates.module';
import { StockModule } from '../stock/stock.module';
import { PurchaseOrdersService } from './purchase-orders.service';
import { PurchasesController } from './purchases.controller';
import { PurchasesService } from './purchases.service';

@Module({
  imports: [StockModule, ExchangeRatesModule],
  controllers: [PurchasesController],
  providers: [PurchasesService, PurchaseOrdersService],
})
export class PurchasesModule {}
