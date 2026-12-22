import { createParamDecorator, ExecutionContext, SetMetadata } from '@nestjs/common';
import type { Request } from 'express';
import type { PermissionCode } from '../access/catalog';
import type { AuthContext } from './auth.types';

export const IS_PUBLIC_KEY = 'toppos:isPublic';
export const PERMISSIONS_KEY = 'toppos:permissions';
export const ALLOW_PASSWORD_CHANGE_KEY = 'toppos:allowPasswordChange';
export const ALLOW_INACTIVE_LICENSE_KEY = 'toppos:allowInactiveLicense';

/** Route accessible sans authentification (par défaut TOUTE route exige un jeton). */
export const Public = () => SetMetadata(IS_PUBLIC_KEY, true);

/** Exige que l'utilisateur possède TOUTES les permissions listées. */
export const RequirePermissions = (...permissions: PermissionCode[]) =>
  SetMetadata(PERMISSIONS_KEY, permissions);

/** Autorise la route même si l'utilisateur doit encore changer son mot de passe temporaire. */
export const AllowPasswordChange = () => SetMetadata(ALLOW_PASSWORD_CHANGE_KEY, true);

/** Autorise la route même si la licence est inactive (profil, déconnexion, état de licence). */
export const AllowInactiveLicense = () => SetMetadata(ALLOW_INACTIVE_LICENSE_KEY, true);

/** Injecte le contexte authentifié (établi par le garde JWT, jamais par le client). */
export const CurrentAuth = createParamDecorator(
  (_: unknown, ctx: ExecutionContext): AuthContext => {
    const request = ctx.switchToHttp().getRequest<Request>();
    if (!request.auth) {
      throw new Error('CurrentAuth utilisé sur une route non authentifiée');
    }
    return request.auth;
  },
);
