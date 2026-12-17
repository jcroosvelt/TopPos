import { Module } from '@nestjs/common';
import { ProductsController } from './products.controller';
import { ProductsService } from './products.service';
import { ReferenceController } from './reference.controller';
import { ReferenceService } from './reference.service';

@Module({
  controllers: [ReferenceController, ProductsController],
  providers: [ReferenceService, ProductsService],
  exports: [ProductsService],
})
export class CatalogModule {}
