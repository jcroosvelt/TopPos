import { Module } from '@nestjs/common';
import { StockModule } from '../stock/stock.module';
import { PurchaseOrdersService } from './purchase-orders.service';
import { PurchasesController } from './purchases.controller';
import { PurchasesService } from './purchases.service';

@Module({
  imports: [StockModule],
  controllers: [PurchasesController],
  providers: [PurchasesService, PurchaseOrdersService],
})
export class PurchasesModule {}
