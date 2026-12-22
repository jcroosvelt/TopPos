import {
  CanActivate,
  ExecutionContext,
  ForbiddenException,
  Injectable,
  UnauthorizedException,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { SetMetadata } from '@nestjs/common';
import type { Request } from 'express';
import { TokenService } from '../auth/token.service';
import { PrismaService } from '../prisma/prisma.service';
import './platform.types';

export const ALLOW_PLATFORM_PASSWORD_CHANGE = 'toppos:allowPlatformPasswordChange';
export const AllowPlatformPasswordChange = () => SetMetadata(ALLOW_PLATFORM_PASSWORD_CHANGE, true);

/**
 * Garde des routes `/admin/**` (éditeur uniquement). Ces routes sont `@Public()` pour le garde
 * global des commerces ; CE garde les protège : jeton d'audience `toppos-platform`, compte relu en
 * base à chaque requête (suspension immédiate), changement de mot de passe obligatoire.
 */
@Injectable()
export class PlatformGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly tokens: TokenService,
    private readonly prisma: PrismaService,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const request = context.switchToHttp().getRequest<Request>();
    const header = request.header('authorization');
    const match = header ? /^Bearer ([A-Za-z0-9._-]+)$/.exec(header) : null;
    if (!match) throw new UnauthorizedException('Authentification requise');
    const adminId = this.tokens.verifyPlatform(match[1]);

    const admin = await this.prisma.withPlatform((tx) =>
      tx.platformAdmin.findUnique({ where: { id: adminId } }),
    );
    if (!admin || admin.status !== 'active') {
      throw new UnauthorizedException('Session invalide ou révoquée');
    }
    request.platformAdmin = {
      id: admin.id,
      email: admin.email,
      fullName: admin.fullName,
      mustChangePassword: admin.mustChangePassword,
      requestId: request.requestId,
    };
    if (
      admin.mustChangePassword &&
      !this.reflector.getAllAndOverride<boolean>(ALLOW_PLATFORM_PASSWORD_CHANGE, [
        context.getHandler(),
        context.getClass(),
      ])
    ) {
      throw new ForbiddenException({
        code: 'password_change_required',
        message: 'Changement de mot de passe requis',
      });
    }
    return true;
  }
}
