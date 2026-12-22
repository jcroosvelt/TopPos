import {
  CanActivate,
  ExecutionContext,
  ForbiddenException,
  Injectable,
  UnauthorizedException,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import type { Request } from 'express';
import { LicenseService } from '../licensing/license.service';
import { ALLOW_INACTIVE_LICENSE_KEY, ALLOW_PASSWORD_CHANGE_KEY, IS_PUBLIC_KEY } from './decorators';
import { SessionContextService } from './session-context.service';
import { TokenService } from './token.service';

/**
 * Garde GLOBAL : toute route exige un jeton valide, sauf si elle est marquée `@Public()`.
 * Un oubli de décorateur échoue donc « fermé » (401) et non « ouvert ».
 */
@Injectable()
export class JwtAuthGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly tokens: TokenService,
    private readonly sessions: SessionContextService,
    private readonly licenses: LicenseService,
  ) {}

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const targets = [context.getHandler(), context.getClass()];
    if (this.reflector.getAllAndOverride<boolean>(IS_PUBLIC_KEY, targets)) return true;

    const request = context.switchToHttp().getRequest<Request>();
    const header = request.header('authorization');
    const match = header ? /^Bearer ([A-Za-z0-9._-]+)$/.exec(header) : null;
    if (!match) throw new UnauthorizedException('Authentification requise');

    const claims = this.tokens.verifyAccess(match[1]);
    const auth = await this.sessions.load(claims);
    if (!auth) throw new UnauthorizedException('Session invalide ou révoquée');
    auth.requestId = request.requestId;
    request.auth = auth;

    // Licence : validée côté serveur à chaque requête (aucune confiance dans l'application).
    if (!this.reflector.getAllAndOverride<boolean>(ALLOW_INACTIVE_LICENSE_KEY, targets)) {
      await this.licenses.assertActive(auth.tenantId);
    }

    if (
      auth.mustChangePassword &&
      !this.reflector.getAllAndOverride<boolean>(ALLOW_PASSWORD_CHANGE_KEY, targets)
    ) {
      throw new ForbiddenException({
        code: 'password_change_required',
        message: 'Changement de mot de passe requis',
      });
    }
    return true;
  }
}
