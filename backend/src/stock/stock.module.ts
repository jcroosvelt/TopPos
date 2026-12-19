import { Module } from '@nestjs/common';
import { CountsService } from './counts.service';
import { TransfersService } from './transfers.service';
import { StockController } from './stock.controller';
import { StockService } from './stock.service';

@Module({
  controllers: [StockController],
  providers: [StockService, CountsService, TransfersService],
  exports: [StockService],
})
export class StockModule {}
