import { Transform, Type } from 'class-transformer';
import {
  IsEmail,
  IsEnum,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Matches,
  MaxLength,
  ValidateNested,
} from 'class-validator';

const trimLower = ({ value }: { value: unknown }) =>
  typeof value === 'string' ? value.trim().toLowerCase() : value;

export enum DevicePlatformDto {
  android = 'android',
  web = 'web',
}

export class DeviceInfoDto {
  /** Identifiant d'un appareil déjà enregistré (renvoyé par une connexion précédente). */
  @IsOptional()
  @IsUUID()
  id?: string;

  @IsString()
  @Length(1, 120)
  name!: string;

  @IsEnum(DevicePlatformDto)
  platform!: DevicePlatformDto;
}

export class LoginDto {
  /** Code entreprise (slug) communiqué par l'éditeur. */
  @Transform(trimLower)
  @IsString()
  @Matches(/^[a-z0-9]+(-[a-z0-9]+)*$/, { message: 'Code entreprise invalide' })
  @MaxLength(63)
  tenant!: string;

  @Transform(trimLower)
  @IsEmail()
  @MaxLength(254)
  email!: string;

  @IsString()
  @Length(1, 128)
  password!: string;

  @IsOptional()
  @ValidateNested()
  @Type(() => DeviceInfoDto)
  device?: DeviceInfoDto;
}

export class RefreshDto {
  @IsString()
  @Length(40, 200)
  refreshToken!: string;
}

export class ChangePasswordDto {
  @IsString()
  @Length(1, 128)
  currentPassword!: string;

  @IsString()
  @Length(1, 128)
  newPassword!: string;
}
