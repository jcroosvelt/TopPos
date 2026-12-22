import {
  Body,
  Controller,
  Get,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Patch,
  Post,
  Put,
  Query,
  UseGuards,
  Req,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import type { Request } from 'express';
import { Public } from '../auth/decorators';
import { authLimit } from '../auth/throttle';
import { CurrentAdmin } from './decorators';
import {
  AdminChangePasswordDto,
  AdminLoginDto,
  MfaCodeDto,
  AppVersionDto,
  CreateClientDto,
  CreateInstallationDto,
  CreateLicenseDto,
  PageDto,
  ReasonDto,
  RenewLicenseDto,
  SetModulesDto,
  SupportRecordDto,
  UpdateClientDto,
  UpdateLicenseDto,
} from './dto/platform.dto';
import { PlatformAuthService } from './platform-auth.service';
import { AllowPlatformPasswordChange, PlatformGuard } from './platform.guard';
import { PlatformService } from './platform.service';
import type { PlatformAdminContext } from './platform.types';

/** Connexion de l'éditeur (aucune inscription : les comptes sont créés par script). */
@ApiTags('admin')
@Public()
@Controller('admin/auth')
export class PlatformAuthController {
  constructor(private readonly auth: PlatformAuthService) {}

  @Post('login')
  @HttpCode(200)
  @Throttle({ default: { limit: authLimit(5), ttl: 60_000 } })
  login(@Body() dto: AdminLoginDto, @Req() req: Request) {
    return this.auth.login(dto.email, dto.password, req.requestId, dto.code);
  }

  @Get('me')
  @UseGuards(PlatformGuard)
  @AllowPlatformPasswordChange()
  @ApiBearerAuth()
  me(@CurrentAdmin() admin: PlatformAdminContext) {
    return this.auth.profile(admin);
  }

  @Post('mfa/setup')
  @UseGuards(PlatformGuard)
  @ApiBearerAuth()
  mfaSetup(@CurrentAdmin() admin: PlatformAdminContext) {
    return this.auth.mfaSetup(admin);
  }

  @Post('mfa/enable')
  @HttpCode(204)
  @UseGuards(PlatformGuard)
  @Throttle({ default: { limit: authLimit(5), ttl: 60_000 } })
  @ApiBearerAuth()
  async mfaEnable(
    @CurrentAdmin() admin: PlatformAdminContext,
    @Body() dto: MfaCodeDto,
  ): Promise<void> {
    await this.auth.mfaEnable(admin, dto.code);
  }

  @Post('mfa/disable')
  @HttpCode(204)
  @UseGuards(PlatformGuard)
  @Throttle({ default: { limit: authLimit(5), ttl: 60_000 } })
  @ApiBearerAuth()
  async mfaDisable(
    @CurrentAdmin() admin: PlatformAdminContext,
    @Body() dto: MfaCodeDto,
  ): Promise<void> {
    await this.auth.mfaDisable(admin, dto.code, dto.password ?? '');
  }

  @Post('change-password')
  @HttpCode(204)
  @UseGuards(PlatformGuard)
  @AllowPlatformPasswordChange()
  @Throttle({ default: { limit: authLimit(5), ttl: 60_000 } })
  @ApiBearerAuth()
  async changePassword(
    @CurrentAdmin() admin: PlatformAdminContext,
    @Body() dto: AdminChangePasswordDto,
  ): Promise<void> {
    await this.auth.changePassword(admin, dto.currentPassword, dto.newPassword);
  }
}

@ApiTags('admin')
@ApiBearerAuth()
@Public()
@UseGuards(PlatformGuard)
@Controller('admin')
export class PlatformController {
  constructor(private readonly platform: PlatformService) {}

  // Clients
  @Get('clients') listClients() {
    return this.platform.listClients();
  }
  @Get('clients/:id') getClient(@Param('id', ParseUUIDPipe) id: string) {
    return this.platform.getClient(id);
  }
  @Post('clients') createClient(
    @CurrentAdmin() a: PlatformAdminContext,
    @Body() dto: CreateClientDto,
  ) {
    return this.platform.createClient(a, dto);
  }
  @Patch('clients/:id') updateClient(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateClientDto,
  ) {
    return this.platform.updateClient(a, id, dto);
  }

  // Installations
  @Get('installations') listInstallations() {
    return this.platform.listInstallations();
  }
  @Get('installations/:id') getInstallation(@Param('id', ParseUUIDPipe) id: string) {
    return this.platform.getInstallation(id);
  }
  @Post('installations') createInstallation(
    @CurrentAdmin() a: PlatformAdminContext,
    @Body() dto: CreateInstallationDto,
  ) {
    return this.platform.createInstallation(a, dto);
  }
  @Post('installations/:id/activate')
  @HttpCode(200)
  activateInstallation(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
  ) {
    return this.platform.setInstallationStatus(a, id, 'activate');
  }
  @Post('installations/:id/suspend')
  @HttpCode(200)
  suspendInstallation(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: ReasonDto,
  ) {
    return this.platform.setInstallationStatus(a, id, 'suspend', dto.reason);
  }
  @Post('installations/:id/reactivate')
  @HttpCode(200)
  reactivateInstallation(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
  ) {
    return this.platform.setInstallationStatus(a, id, 'reactivate');
  }
  @Post('installations/:id/decommission')
  @HttpCode(200)
  decommissionInstallation(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: ReasonDto,
  ) {
    return this.platform.setInstallationStatus(a, id, 'decommission', dto.reason);
  }
  @Put('installations/:id/modules')
  setModules(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetModulesDto,
  ) {
    return this.platform.setModules(a, id, dto);
  }
  @Put('installations/:id/version')
  setVersion(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: AppVersionDto,
  ) {
    return this.platform.setAppVersion(a, id, dto.appVersion);
  }
  @Post('installations/:id/support')
  addSupport(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SupportRecordDto,
  ) {
    return this.platform.addSupportRecord(a, id, dto);
  }

  // Licences
  @Get('licenses') listLicenses(@Query() q: PageDto) {
    return this.platform.listLicenses(q.installationId);
  }
  @Post('licenses') createLicense(
    @CurrentAdmin() a: PlatformAdminContext,
    @Body() dto: CreateLicenseDto,
  ) {
    return this.platform.createLicense(a, dto);
  }
  @Patch('licenses/:id') updateLicense(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateLicenseDto,
  ) {
    return this.platform.updateLicense(a, id, dto);
  }
  @Post('licenses/:id/activate')
  @HttpCode(200)
  activateLicense(@CurrentAdmin() a: PlatformAdminContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.platform.activateLicense(a, id);
  }
  @Post('licenses/:id/rotate-key')
  @HttpCode(200)
  rotateKey(@CurrentAdmin() a: PlatformAdminContext, @Param('id', ParseUUIDPipe) id: string) {
    return this.platform.rotateLicenseKey(a, id);
  }
  @Post('licenses/:id/renew')
  @HttpCode(200)
  renewLicense(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: RenewLicenseDto,
  ) {
    return this.platform.renewLicense(a, id, dto.expiresAt);
  }
  @Post('licenses/:id/suspend')
  @HttpCode(200)
  suspendLicense(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: ReasonDto,
  ) {
    return this.platform.suspendLicense(a, id, dto.reason);
  }
  @Post('licenses/:id/revoke')
  @HttpCode(200)
  revokeLicense(
    @CurrentAdmin() a: PlatformAdminContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: ReasonDto,
  ) {
    return this.platform.revokeLicense(a, id, dto.reason);
  }
  @Get('licenses/:id/events') licenseEvents(@Param('id', ParseUUIDPipe) id: string) {
    return this.platform.listLicenseEvents(id);
  }

  // Audit
  @Get('audit') audit(@Query() q: PageDto) {
    return this.platform.listAudit(q.installationId, q.limit);
  }
}
