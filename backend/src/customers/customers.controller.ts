import {
  Body,
  Controller,
  Get,
  Headers,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Query,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { PageQuery } from '../common/pagination';
import { CustomersService } from './customers.service';
import {
  CreateCustomerDto,
  CustomerListQuery,
  CustomerPaymentDto,
  UpdateCustomerDto,
} from './dto/customers.dto';

@ApiTags('customers')
@ApiBearerAuth()
@Controller('customers')
export class CustomersController {
  constructor(private readonly customers: CustomersService) {}

  @Get()
  @RequirePermissions('customers.view')
  list(@CurrentAuth() auth: AuthContext, @Query() q: CustomerListQuery) {
    return this.customers.list(auth, q);
  }

  @Post()
  @RequirePermissions('customers.manage')
  create(@CurrentAuth() auth: AuthContext, @Body() dto: CreateCustomerDto) {
    return this.customers.create(auth, dto);
  }

  @Get(':id')
  @RequirePermissions('customers.view')
  get(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.customers.get(auth, id);
  }

  @Patch(':id')
  @RequirePermissions('customers.manage')
  update(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateCustomerDto,
  ) {
    return this.customers.update(auth, id, dto);
  }

  @Get(':id/ledger')
  @RequirePermissions('customers.view')
  ledger(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Query() q: PageQuery,
  ) {
    return this.customers.ledger(auth, id, q);
  }

  /** Règlement d'une créance (espèces : caisse ouverte requise ; autre moyen : compte requis). */
  @Post(':id/payments')
  @RequirePermissions('customers.view')
  pay(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: CustomerPaymentDto,
    @Headers('idempotency-key') key?: string,
  ) {
    return this.customers.pay(auth, id, dto, key);
  }
}
