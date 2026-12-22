import { Transform, Type } from 'class-transformer';
import {
  ArrayUnique,
  IsArray,
  IsEmail,
  IsIn,
  IsInt,
  IsISO8601,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Matches,
  Max,
  MaxLength,
  Min,
} from 'class-validator';
import { OPTIONAL_MODULE_CODES } from '../../licensing/modules';

const trim = ({ value }: { value: unknown }) => (typeof value === 'string' ? value.trim() : value);
const trimLower = ({ value }: { value: unknown }) =>
  typeof value === 'string' ? value.trim().toLowerCase() : value;

export class AdminLoginDto {
  @Transform(trimLower)
  @IsEmail()
  @MaxLength(254)
  email!: string;

  @IsString()
  @Length(1, 200)
  password!: string;

  /** Code à 6 chiffres, obligatoire si la double authentification est activée. */
  @IsOptional()
  @Matches(/^\d{6}$/)
  code?: string;
}

export class MfaCodeDto {
  @Matches(/^\d{6}$/)
  code!: string;

  @IsOptional()
  @IsString()
  @Length(1, 200)
  password?: string;
}

export class AdminChangePasswordDto {
  @IsString()
  @Length(1, 200)
  currentPassword!: string;

  @IsString()
  @Length(12, 200)
  newPassword!: string;
}

export class CreateClientDto {
  @Transform(trim)
  @IsString()
  @Length(2, 200)
  legalName!: string;

  @IsOptional() @Transform(trim) @IsString() @MaxLength(200) contactName?: string;
  @IsOptional() @Transform(trimLower) @IsEmail() @MaxLength(254) contactEmail?: string;
  @IsOptional() @Transform(trim) @IsString() @MaxLength(32) contactPhone?: string;
  @IsOptional() @IsString() @MaxLength(2000) notes?: string;
}

export class UpdateClientDto {
  @IsOptional() @Transform(trim) @IsString() @Length(2, 200) legalName?: string;
  @IsOptional() @Transform(trim) @IsString() @MaxLength(200) contactName?: string;
  @IsOptional() @Transform(trimLower) @IsEmail() @MaxLength(254) contactEmail?: string;
  @IsOptional() @Transform(trim) @IsString() @MaxLength(32) contactPhone?: string;
  @IsOptional() @IsString() @MaxLength(2000) notes?: string;
}

const moduleList = () => IsIn(OPTIONAL_MODULE_CODES, { each: true });

export class CreateInstallationDto {
  /** Dossier client existant ; sinon `legalName` crée le dossier. */
  @IsOptional() @IsUUID() clientCompanyId?: string;

  @Transform(trim)
  @IsString()
  @Length(2, 200)
  legalName!: string;

  @Transform(trimLower)
  @IsString()
  @Matches(/^[a-z0-9]+(-[a-z0-9]+)*$/, { message: 'Code entreprise invalide' })
  @Length(2, 40)
  slug!: string;

  @Transform(({ value }: { value: unknown }) =>
    typeof value === 'string' ? value.trim().toUpperCase() : value,
  )
  @Matches(/^[A-Z]{3}$/)
  baseCurrency!: string;

  @Transform(trimLower)
  @IsEmail()
  ownerEmail!: string;

  @Transform(trim)
  @IsString()
  @Length(2, 200)
  ownerFullName!: string;

  @IsOptional() @IsIn(['development', 'staging', 'production']) environment?:
    'development' | 'staging' | 'production';
  @IsOptional() @IsArray() @ArrayUnique() @moduleList() modules?: string[];
}

export class ReasonDto {
  @IsOptional() @IsString() @MaxLength(300) reason?: string;
}

export class SetModulesDto {
  @IsArray()
  @ArrayUnique()
  @moduleList()
  modules!: string[];
}

export class LimitsDto {
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(100000) maxBranches?: number | null;
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(100000) maxDevices?: number | null;
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(100000) maxUsers?: number | null;
}

export class CreateLicenseDto extends LimitsDto {
  @IsUUID() installationId!: string;
  @IsOptional() @IsISO8601() startsAt?: string;
  @IsISO8601() expiresAt!: string;
  /** Tolérance hors ligne, en heures (0 = aucune). */
  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(24 * 90) offlineGraceHours?: number;
  @IsOptional() @IsString() @MaxLength(64) planName?: string;
}

export class UpdateLicenseDto extends LimitsDto {
  @IsOptional() @Type(() => Number) @IsInt() @Min(0) @Max(24 * 90) offlineGraceHours?: number;
  @IsOptional() @IsString() @MaxLength(64) planName?: string;
}

export class RenewLicenseDto {
  @IsISO8601() expiresAt!: string;
}

export class SupportRecordDto {
  @IsIn(['note', 'incident', 'update', 'backup', 'support'])
  kind!: 'note' | 'incident' | 'update' | 'backup' | 'support';

  @Transform(trim) @IsString() @Length(2, 300) summary!: string;
  @IsOptional() @IsString() @MaxLength(5000) details?: string;
}

export class AppVersionDto {
  @IsString() @Length(1, 40) appVersion!: string;
}

export class PageDto {
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(200) limit?: number;
  @IsOptional() @IsUUID() installationId?: string;
}
