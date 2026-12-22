import { Controller, Get } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { AllowInactiveLicense, AllowPasswordChange, CurrentAuth } from '../auth/decorators';
import { LicenseService } from './license.service';

@ApiTags('license')
@ApiBearerAuth()
@Controller('license')
export class LicenseController {
  constructor(private readonly licenses: LicenseService) {}

  /** État de la licence de l'installation (relu côté serveur à chaque appel). */
  @Get('status')
  @AllowInactiveLicense()
  @AllowPasswordChange()
  status(@CurrentAuth() auth: AuthContext) {
    return this.licenses.statusFor(auth.tenantId);
  }
}
