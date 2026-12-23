import { Body, Controller, Get, HttpCode, Post, Req } from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { Throttle } from '@nestjs/throttler';
import type { Request } from 'express';
import type { AuthContext } from './auth.types';
import { authLimit } from './throttle';
import { AuthService, RequestMeta } from './auth.service';
import { AllowInactiveLicense, AllowPasswordChange, CurrentAuth, Public } from './decorators';
import { ChangePasswordDto, LoginDto, RefreshDto } from './dto/auth.dto';

function metaOf(req: Request): RequestMeta {
  return { userAgent: req.header('user-agent'), requestId: req.requestId };
}

@ApiTags('auth')
@Controller('auth')
export class AuthController {
  constructor(private readonly auth: AuthService) {}

  @Public()
  @Post('login')
  @HttpCode(200)
  @Throttle({ default: { limit: authLimit(30), ttl: 60_000 } })
  @ApiOperation({
    summary: 'Connexion (code entreprise + e-mail + mot de passe)',
    description:
      "Réponse identique pour un compte ou une entreprise inconnus. Verrouillage temporaire après plusieurs échecs. L'appareil, s'il est fourni, est enregistré par le serveur.",
  })
  login(@Body() dto: LoginDto, @Req() req: Request) {
    return this.auth.login(dto, metaOf(req));
  }

  @Public()
  @Post('refresh')
  @HttpCode(200)
  @Throttle({ default: { limit: authLimit(60), ttl: 60_000 } })
  @ApiOperation({ summary: 'Renouvelle les jetons (rotation du jeton de rafraîchissement)' })
  refresh(@Body() dto: RefreshDto, @Req() req: Request) {
    return this.auth.refresh(dto.refreshToken, metaOf(req));
  }

  @Post('logout')
  @HttpCode(204)
  @AllowInactiveLicense()
  @AllowPasswordChange()
  @ApiBearerAuth()
  @ApiOperation({ summary: 'Ferme la session courante' })
  async logout(@CurrentAuth() auth: AuthContext): Promise<void> {
    await this.auth.logout(auth);
  }

  @Get('me')
  @AllowInactiveLicense()
  @AllowPasswordChange()
  @ApiBearerAuth()
  @ApiOperation({ summary: "Profil, rôle et permissions effectives de l'utilisateur connecté" })
  me(@CurrentAuth() auth: AuthContext) {
    return this.auth.profileWithLicense(auth);
  }

  @Post('change-password')
  @HttpCode(204)
  @AllowPasswordChange()
  @Throttle({ default: { limit: authLimit(10), ttl: 60_000 } })
  @ApiBearerAuth()
  @ApiOperation({ summary: 'Change le mot de passe (ferme les autres sessions)' })
  async changePassword(
    @CurrentAuth() auth: AuthContext,
    @Body() dto: ChangePasswordDto,
  ): Promise<void> {
    await this.auth.changePassword(auth, dto);
  }
}
