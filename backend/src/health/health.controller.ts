import { Controller, Get, HttpException, HttpStatus } from '@nestjs/common';
import {
  ApiOkResponse,
  ApiOperation,
  ApiServiceUnavailableResponse,
  ApiTags,
} from '@nestjs/swagger';
import { SkipThrottle } from '@nestjs/throttler';
import { Public } from '../auth/decorators';
import { PrismaService } from '../prisma/prisma.service';
import { APP_VERSION } from './version';

@ApiTags('health')
@Public()
@Controller('health')
export class HealthController {
  constructor(private readonly prisma: PrismaService) {}

  @Get()
  @SkipThrottle()
  @ApiOperation({ summary: 'Sonde de vivacité (ne touche pas la base de données)' })
  @ApiOkResponse({ description: "L'API répond." })
  liveness() {
    return {
      status: 'ok',
      service: 'toppos-api',
      version: APP_VERSION,
      timestamp: new Date().toISOString(),
    };
  }

  @Get('ready')
  @SkipThrottle()
  @ApiOperation({ summary: 'Sonde de disponibilité (vérifie la base de données)' })
  @ApiOkResponse({ description: "L'API et la base de données répondent." })
  @ApiServiceUnavailableResponse({ description: 'La base de données est indisponible.' })
  async readiness() {
    const startedAt = Date.now();
    try {
      await this.prisma.ping();
    } catch {
      throw new HttpException('Base de données indisponible', HttpStatus.SERVICE_UNAVAILABLE);
    }
    return {
      status: 'ok',
      service: 'toppos-api',
      version: APP_VERSION,
      database: { status: 'up', latencyMs: Date.now() - startedAt },
      timestamp: new Date().toISOString(),
    };
  }
}
