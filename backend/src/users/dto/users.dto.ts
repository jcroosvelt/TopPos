import { Transform } from 'class-transformer';
import { IsEmail, IsEnum, IsOptional, IsString, IsUUID, Length, MaxLength } from 'class-validator';

const trimLower = ({ value }: { value: unknown }) =>
  typeof value === 'string' ? value.trim().toLowerCase() : value;

export class CreateUserDto {
  @Transform(trimLower)
  @IsEmail()
  @MaxLength(254)
  email!: string;

  @IsString()
  @Length(1, 200)
  fullName!: string;

  @IsUUID()
  roleId!: string;

  /** Absent ou null = accès à toutes les succursales. */
  @IsOptional()
  @IsUUID()
  branchId?: string | null;
}

export enum ManagedMembershipStatus {
  active = 'active',
  suspended = 'suspended',
}

export class UpdateUserDto {
  @IsOptional()
  @IsUUID()
  roleId?: string;

  @IsOptional()
  @IsUUID()
  branchId?: string | null;

  @IsOptional()
  @IsEnum(ManagedMembershipStatus)
  status?: ManagedMembershipStatus;
}
