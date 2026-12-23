import { DynamicModule, Module } from '@nestjs/common';
import { APP_GUARD } from '@nestjs/core';
import { ThrottlerModule } from '@nestjs/throttler';
import { APP_ENV, AppEnv, parseEnv } from './config/env';
import { ClientThrottlerGuard } from './common/client-throttler.guard';
import { AuditModule } from './audit/audit.module';
import { AuthModule } from './auth/auth.module';
import { JwtAuthGuard } from './auth/jwt-auth.guard';
import { PermissionsGuard } from './auth/permissions.guard';
import { CatalogModule } from './catalog/catalog.module';
import { SalesModule } from './sales/sales.module';
import { CustomersModule } from './customers/customers.module';
import { FinanceModule } from './finance/finance.module';
import { ExchangeRatesModule } from './exchange-rates/exchange-rates.module';
import { ModuleGuard } from './licensing/module.guard';
import { LicensingModule } from './licensing/licensing.module';
import { LoyaltyModule } from './loyalty/loyalty.module';
import { SectorPricingModule } from './sectors/pricing/sector-pricing.module';
import { SectorsModule } from './sectors/sectors.module';
import { ReportsModule } from './reports/reports.module';
import { PurchasesModule } from './purchases/purchases.module';
import { SyncModule } from './sync/sync.module';
import { StockModule } from './stock/stock.module';
import { BranchesModule } from './branches/branches.module';
import { BusinessModule } from './business/business.module';
import { DevicesModule } from './devices/devices.module';
import { ProvisioningModule } from './provisioning/provisioning.module';
import { RolesModule } from './roles/roles.module';
import { UsersModule } from './users/users.module';
import { HealthModule } from './health/health.module';
import { PlatformModule } from './platform/platform.module';
import { PrismaModule } from './prisma/prisma.module';

@Module({})
export class AppModule {
  static register(env: AppEnv = parseEnv()): DynamicModule {
    return {
      module: AppModule,
      imports: [
        ThrottlerModule.forRoot([
          { ttl: env.THROTTLE_TTL_SECONDS * 1000, limit: env.THROTTLE_LIMIT },
        ]),
        PrismaModule,
        LicensingModule,
        AuthModule,
        AuditModule,
        UsersModule,
        RolesModule,
        BranchesModule,
        BusinessModule,
        DevicesModule,
        SectorPricingModule,
        CatalogModule,
        StockModule,
        SalesModule,
        CustomersModule,
        FinanceModule,
        LoyaltyModule,
        ExchangeRatesModule,
        ReportsModule,
        PurchasesModule,
        SectorsModule,
        SyncModule,
        ProvisioningModule,
        PlatformModule,
        HealthModule,
      ],
      providers: [
        { provide: APP_ENV, useValue: env },
        { provide: APP_GUARD, useClass: ClientThrottlerGuard },
        { provide: APP_GUARD, useClass: JwtAuthGuard },
        { provide: APP_GUARD, useClass: PermissionsGuard },
        { provide: APP_GUARD, useClass: ModuleGuard },
      ],
      exports: [APP_ENV],
      global: true,
    };
  }
}
