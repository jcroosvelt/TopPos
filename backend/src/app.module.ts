import { DynamicModule, Module } from '@nestjs/common';
import { APP_GUARD } from '@nestjs/core';
import { ThrottlerGuard, ThrottlerModule } from '@nestjs/throttler';
import { APP_ENV, AppEnv, parseEnv } from './config/env';
import { HealthModule } from './health/health.module';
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
        HealthModule,
      ],
      providers: [
        { provide: APP_ENV, useValue: env },
        { provide: APP_GUARD, useClass: ThrottlerGuard },
      ],
      exports: [APP_ENV],
      global: true,
    };
  }
}
