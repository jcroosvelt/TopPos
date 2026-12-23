import { Injectable } from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import {
  InjectThrottlerOptions,
  InjectThrottlerStorage,
  ThrottlerGuard,
  ThrottlerStorage,
} from '@nestjs/throttler';
import type { ThrottlerModuleOptions } from '@nestjs/throttler';
import type { Request } from 'express';
import { TokenService } from '../auth/token.service';

/**
 * Limitation de débit par SESSION pour un jeton authentique, par adresse IP sinon.
 * Les caisses d'un même commerce sortent par la même adresse : elles ne partagent plus un quota.
 * Un jeton falsifié retombe sur l'adresse IP : en inventer ne donne pas de quota supplémentaire.
 */
@Injectable()
export class ClientThrottlerGuard extends ThrottlerGuard {
  constructor(
    @InjectThrottlerOptions() options: ThrottlerModuleOptions,
    @InjectThrottlerStorage() storage: ThrottlerStorage,
    reflector: Reflector,
    private readonly tokens: TokenService,
  ) {
    super(options, storage, reflector);
  }

  protected override async getTracker(req: Record<string, unknown>): Promise<string> {
    const request = req as unknown as Request;
    const match = /^Bearer ([A-Za-z0-9._-]+)$/.exec(request.header('authorization') ?? '');
    if (match) {
      try {
        return `session:${this.tokens.verifyAccess(match[1]).sid}`;
      } catch {
        // Jeton invalide : traité comme une requête anonyme.
      }
    }
    return super.getTracker(req);
  }
}
