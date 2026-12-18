import { Body, Controller, Get, HttpCode, Post, Query } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { SyncPullQuery, SyncPushDto } from './dto/sync.dto';
import { SyncService } from './sync.service';

@ApiTags('sync')
@ApiBearerAuth()
@Controller('sync')
export class SyncController {
  constructor(private readonly sync: SyncService) {}

  /** Lot d'opérations hors ligne : résultat individuel pour chacune (200 même en succès partiel). */
  @Post('push')
  @HttpCode(200)
  @RequirePermissions('sales.create')
  push(@CurrentAuth() auth: AuthContext, @Body() dto: SyncPushDto) {
    return this.sync.push(auth, dto);
  }

  @Get('pull')
  @RequirePermissions('sales.create')
  pull(@CurrentAuth() auth: AuthContext, @Query() q: SyncPullQuery) {
    return this.sync.pull(auth, q);
  }
}
