import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Post,
  Put,
} from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { CreateRoleDto, SetRolePermissionsDto } from './dto/roles.dto';
import { RolesService } from './roles.service';

@ApiTags('roles')
@ApiBearerAuth()
@Controller()
export class RolesController {
  constructor(private readonly roles: RolesService) {}

  @Get('roles')
  @RequirePermissions('users.manage')
  list(@CurrentAuth() auth: AuthContext) {
    return this.roles.list(auth);
  }

  @Get('permissions')
  @RequirePermissions('users.manage')
  catalog(@CurrentAuth() auth: AuthContext) {
    return this.roles.catalog(auth);
  }

  @Post('roles')
  @RequirePermissions('roles.manage')
  create(@CurrentAuth() auth: AuthContext, @Body() dto: CreateRoleDto) {
    return this.roles.create(auth, dto);
  }

  @Put('roles/:id/permissions')
  @RequirePermissions('roles.manage')
  setPermissions(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: SetRolePermissionsDto,
  ) {
    return this.roles.setPermissions(auth, id, dto);
  }

  @Delete('roles/:id')
  @HttpCode(204)
  @RequirePermissions('roles.manage')
  async remove(@CurrentAuth() auth: AuthContext, @Param('id', ParseUUIDPipe) id: string) {
    await this.roles.remove(auth, id);
  }
}
