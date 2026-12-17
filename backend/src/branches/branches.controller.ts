import { Body, Controller, Get, Param, ParseUUIDPipe, Patch, Post } from '@nestjs/common';
import { ApiBearerAuth, ApiTags } from '@nestjs/swagger';
import type { AuthContext } from '../auth/auth.types';
import { CurrentAuth, RequirePermissions } from '../auth/decorators';
import { BranchesService } from './branches.service';
import { CreateBranchDto, UpdateBranchDto } from './dto/branches.dto';

@ApiTags('branches')
@ApiBearerAuth()
@Controller('branches')
export class BranchesController {
  constructor(private readonly branches: BranchesService) {}

  /** Lecture ouverte à tout membre authentifié de l'entreprise (nécessaire à l'interface). */
  @Get()
  list(@CurrentAuth() auth: AuthContext) {
    return this.branches.list(auth);
  }

  @Post()
  @RequirePermissions('branches.manage')
  create(@CurrentAuth() auth: AuthContext, @Body() dto: CreateBranchDto) {
    return this.branches.create(auth, dto);
  }

  @Patch(':id')
  @RequirePermissions('branches.manage')
  update(
    @CurrentAuth() auth: AuthContext,
    @Param('id', ParseUUIDPipe) id: string,
    @Body() dto: UpdateBranchDto,
  ) {
    return this.branches.update(auth, id, dto);
  }
}
