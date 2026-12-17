import { Global, Module } from '@nestjs/common';
import { AuditService } from '../audit/audit.service';
import { AuthController } from './auth.controller';
import { AuthService } from './auth.service';
import { PasswordService } from './password.service';
import { SessionContextService } from './session-context.service';
import { TokenService } from './token.service';

@Global()
@Module({
  controllers: [AuthController],
  providers: [AuthService, PasswordService, TokenService, SessionContextService, AuditService],
  exports: [PasswordService, TokenService, SessionContextService, AuditService],
})
export class AuthModule {}
