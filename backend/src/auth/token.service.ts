import { Inject, Injectable, UnauthorizedException } from '@nestjs/common';
import { createHash, randomBytes } from 'node:crypto';
import jwt from 'jsonwebtoken';
import { APP_ENV, AppEnv } from '../config/env';
import type { AccessTokenClaims } from './auth.types';

const ISSUER = 'toppos-api';
const AUDIENCE = 'toppos-clients';
const PLATFORM_AUDIENCE = 'toppos-platform';
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

@Injectable()
export class TokenService {
  constructor(@Inject(APP_ENV) private readonly env: AppEnv) {}

  signAccess(claims: AccessTokenClaims): string {
    return jwt.sign(claims, this.env.JWT_SECRET, {
      algorithm: 'HS256',
      expiresIn: this.env.ACCESS_TOKEN_TTL_SECONDS,
      issuer: ISSUER,
      audience: AUDIENCE,
    });
  }

  /** Jeton de l'éditeur : audience distincte (un jeton commerce ne passe pas ici, et inversement). */
  signPlatform(adminId: string): string {
    return jwt.sign({ sub: adminId, typ: 'platform' }, this.env.JWT_SECRET, {
      algorithm: 'HS256',
      expiresIn: this.env.PLATFORM_TOKEN_TTL_SECONDS,
      issuer: ISSUER,
      audience: PLATFORM_AUDIENCE,
    });
  }

  verifyPlatform(token: string): string {
    try {
      const decoded = jwt.verify(token, this.env.JWT_SECRET, {
        algorithms: ['HS256'],
        issuer: ISSUER,
        audience: PLATFORM_AUDIENCE,
      }) as Record<string, unknown>;
      if (
        decoded.typ !== 'platform' ||
        typeof decoded.sub !== 'string' ||
        !UUID.test(decoded.sub)
      ) {
        throw new Error('revendication');
      }
      return decoded.sub;
    } catch {
      throw new UnauthorizedException('Jeton invalide ou expiré');
    }
  }

  /** Vérifie signature, algorithme (HS256 uniquement), émetteur, audience, expiration et forme. */
  verifyAccess(token: string): AccessTokenClaims {
    try {
      const decoded = jwt.verify(token, this.env.JWT_SECRET, {
        algorithms: ['HS256'],
        issuer: ISSUER,
        audience: AUDIENCE,
      });
      if (typeof decoded !== 'object' || decoded === null) throw new Error('forme');
      const { sub, tid, mid, sid } = decoded as Record<string, unknown>;
      for (const value of [sub, tid, mid, sid]) {
        if (typeof value !== 'string' || !UUID.test(value)) throw new Error('revendication');
      }
      return { sub, tid, mid, sid } as AccessTokenClaims;
    } catch {
      // Message unique : on ne distingue ni jeton expiré, ni falsifié, ni mal formé.
      throw new UnauthorizedException('Jeton invalide ou expiré');
    }
  }

  /**
   * Jeton de rafraîchissement opaque : `<tenantId>.<32 octets aléatoires>`. Le préfixe tenant ne
   * sert QU'À poser le contexte RLS pour retrouver la session ; il n'est jamais une preuve
   * d'identité (seul le hash du jeton complet, stocké en base, authentifie).
   */
  generateRefresh(tenantId: string): { token: string; hash: string } {
    const token = `${tenantId}.${randomBytes(32).toString('base64url')}`;
    return { token, hash: this.hashRefresh(token) };
  }

  hashRefresh(token: string): string {
    return createHash('sha256').update(token).digest('hex');
  }

  parseRefresh(token: string): { tenantId: string } | null {
    const separator = token.indexOf('.');
    if (separator !== 36 || token.length < 60 || token.length > 200) return null;
    const tenantId = token.slice(0, separator);
    return UUID.test(tenantId) ? { tenantId } : null;
  }
}
