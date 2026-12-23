import { Module } from '@nestjs/common';
import { SalesModule } from '../sales/sales.module';
import { SectorsModule } from '../sectors/sectors.module';
import { SyncController } from './sync.controller';
import { SyncService } from './sync.service';

@Module({
  imports: [SectorsModule, SalesModule],
  controllers: [SyncController],
  providers: [SyncService],
})
export class SyncModule {}
