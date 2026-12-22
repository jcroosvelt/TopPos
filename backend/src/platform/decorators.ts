import { createParamDecorator, ExecutionContext } from '@nestjs/common';
import type { Request } from 'express';
import type { PlatformAdminContext } from './platform.types';

export const CurrentAdmin = createParamDecorator(
  (_: unknown, ctx: ExecutionContext): PlatformAdminContext =>
    ctx.switchToHttp().getRequest<Request>().platformAdmin as PlatformAdminContext,
);
