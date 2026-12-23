import { Module } from '@nestjs/common';
import { CountsService } from './counts.service';
import { TransfersService } from './transfers.service';
import { StockController } from './stock.controller';
import { LotsService } from './lots.service';
import { StockService } from './stock.service';

@Module({
  controllers: [StockController],
  providers: [StockService, LotsService, CountsService, TransfersService],
  exports: [StockService, LotsService],
})
export class StockModule {}
