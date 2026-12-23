import { CanActivate, ExecutionContext, Injectable } from '@nestjs/common';
import type { Request } from 'express';
import { LicenseService } from '../licensing/license.service';
import { PrismaService } from '../prisma/prisma.service';

/** Excel et PDF relèvent du module « exports » ; l'écran et le CSV restent toujours inclus. */
@Injectable()
export class ExportFormatGuard implements CanActivate {
  constructor(
    private readonly prisma: PrismaService,
    private readonly licenses: LicenseService,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const req = context.switchToHttp().getRequest<Request>();
    const format = req.query.format;
    const auth = req.auth;
    if (!auth || (format !== 'xlsx' && format !== 'pdf')) return true;
    await this.prisma.withTenant(auth.tenantId, (tx) =>
      this.licenses.assertAnyModule(tx, auth.tenantId, ['exports']),
    );
    return true;
  }
}
