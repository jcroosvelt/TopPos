import { Module } from '@nestjs/common';
import { ProvisioningModule } from '../provisioning/provisioning.module';
import { PlatformAuditService } from './platform-audit.service';
import { PlatformAuthService } from './platform-auth.service';
import { PlatformAuthController, PlatformController } from './platform.controller';
import { PlatformGuard } from './platform.guard';
import { PlatformService } from './platform.service';

@Module({
  imports: [ProvisioningModule],
  controllers: [PlatformAuthController, PlatformController],
  providers: [PlatformGuard, PlatformService, PlatformAuthService, PlatformAuditService],
  exports: [PlatformAuthService],
})
export class PlatformModule {}
