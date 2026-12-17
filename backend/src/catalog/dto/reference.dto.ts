import { Type } from 'class-transformer';
import {
  IsBoolean,
  IsEmail,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Matches,
  Min,
} from 'class-validator';

export class CreateUnitDto {
  @IsString()
  @Matches(/^[A-Za-z0-9._-]{1,16}$/, { message: 'Code invalide' })
  code!: string;

  @IsString()
  @Length(1, 80)
  name!: string;

  @IsOptional()
  @IsBoolean()
  allowDecimal?: boolean;
}

export class UpdateUnitDto {
  @IsOptional() @IsString() @Length(1, 80) name?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
  @Type(() => Number) @IsInt() @Min(1) version!: number;
}

export class CreateCategoryDto {
  @IsString() @Length(1, 120) name!: string;
  @IsOptional() @IsUUID() parentId?: string;
}

export class UpdateCategoryDto {
  @IsOptional() @IsString() @Length(1, 120) name?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
  @Type(() => Number) @IsInt() @Min(1) version!: number;
}

export class CreateBrandDto {
  @IsString() @Length(1, 120) name!: string;
}

export class UpdateBrandDto {
  @IsOptional() @IsString() @Length(1, 120) name?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
  @Type(() => Number) @IsInt() @Min(1) version!: number;
}

export class CreateSupplierDto {
  @IsString() @Length(1, 200) name!: string;
  @IsOptional() @IsString() @Length(1, 40) phone?: string;
  @IsOptional() @IsEmail() email?: string;
  @IsOptional() @IsString() @Length(1, 300) address?: string;
  @IsOptional() @IsString() @Length(1, 1000) notes?: string;
}

export class UpdateSupplierDto {
  @IsOptional() @IsString() @Length(1, 200) name?: string;
  @IsOptional() @IsString() @Length(1, 40) phone?: string;
  @IsOptional() @IsEmail() email?: string;
  @IsOptional() @IsString() @Length(1, 300) address?: string;
  @IsOptional() @IsString() @Length(1, 1000) notes?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
  @Type(() => Number) @IsInt() @Min(1) version!: number;
}
