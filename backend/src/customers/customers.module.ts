import { Module } from '@nestjs/common';
import { SalesModule } from '../sales/sales.module';
import { CustomersController } from './customers.controller';
import { CustomersService } from './customers.service';

@Module({
  imports: [SalesModule],
  controllers: [CustomersController],
  providers: [CustomersService],
})
export class CustomersModule {}
