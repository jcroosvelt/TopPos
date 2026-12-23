import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import type { Request } from 'express';
import { PrismaService } from '../prisma/prisma.service';
import { LicenseService } from './license.service';
import { REQUIRE_MODULE_KEY } from './require-module';
import type { OptionalModule } from './modules';

/** Refuse (403 `module_disabled`) les routes d'un module absent du contrat de l'installation. */
@Injectable()
export class ModuleGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly prisma: PrismaService,
    private readonly licenses: LicenseService,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const modules = this.reflector.getAllAndOverride<OptionalModule[] | undefined>(
      REQUIRE_MODULE_KEY,
      [context.getHandler(), context.getClass()],
    );
    if (!modules?.length) return true;
    const auth = context.switchToHttp().getRequest<Request>().auth;
    if (!auth) return true; // route publique : aucune installation à contrôler
    await this.prisma.withTenant(auth.tenantId, (tx) =>
      this.licenses.assertAnyModule(tx, auth.tenantId, modules),
    );
    return true;
  }
}
