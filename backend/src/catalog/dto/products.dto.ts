import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  ArrayUnique,
  IsArray,
  IsBoolean,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Matches,
  Min,
  ValidateNested,
} from 'class-validator';
import { PageQuery } from '../../common/pagination';
import { IsMoney, IsQuantity, IsRate } from '../../common/decimal';

const SKU = /^[A-Za-z0-9][A-Za-z0-9._\-/]{0,63}$/;
const CODE = /^[A-Za-z0-9._\-/ ]{1,64}$/;

export class VariantInputDto {
  @IsOptional() @IsString() @Length(0, 200) name?: string;
  @IsOptional() @IsString() @Matches(SKU, { message: 'SKU invalide' }) sku?: string;
  @IsOptional() @IsMoney() costPrice?: string;
  @IsMoney() salePrice!: string;
  @IsOptional() @IsMoney() wholesalePrice?: string;
  @IsOptional() @IsMoney() promoPrice?: string;
  @IsOptional() @IsQuantity() minStock?: string;

  @IsOptional()
  @IsArray()
  @ArrayUnique()
  @ArrayMaxSize(20)
  @Matches(CODE, { each: true, message: 'Code-barres invalide' })
  barcodes?: string[];
}

export class CreateProductDto {
  @IsString() @Length(1, 200) name!: string;
  @IsOptional() @IsString() @Length(1, 2000) description?: string;
  @IsOptional() @IsUUID() categoryId?: string;
  @IsOptional() @IsUUID() brandId?: string;
  @IsUUID() unitId!: string;
  @IsOptional() @IsUUID() supplierId?: string;
  @IsOptional()
  @IsString()
  @Matches(/^https:\/\/\S{1,480}$/, { message: 'URL https attendue' })
  imageUrl?: string;
  @IsOptional() @IsBoolean() trackStock?: boolean;
  /** Taxe en % (prix hors taxe). */
  @IsOptional() @IsRate() taxRate?: string;

  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(100)
  @ValidateNested({ each: true })
  @Type(() => VariantInputDto)
  variants!: VariantInputDto[];
}

export class UpdateProductDto {
  @IsOptional() @IsString() @Length(1, 200) name?: string;
  @IsOptional() @IsString() @Length(1, 2000) description?: string;
  /** `null` retire la valeur. */
  @IsOptional() @IsUUID() categoryId?: string | null;
  @IsOptional() @IsUUID() brandId?: string | null;
  @IsOptional() @IsUUID() supplierId?: string | null;
  @IsOptional() @IsUUID() unitId?: string;
  @IsOptional()
  @IsString()
  @Matches(/^https:\/\/\S{1,480}$/, { message: 'URL https attendue' })
  imageUrl?: string;
  @IsOptional() @IsBoolean() trackStock?: boolean;
  /** Taxe en % (prix hors taxe). */
  @IsOptional() @IsRate() taxRate?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
  @Type(() => Number) @IsInt() @Min(1) version!: number;
}

export class UpdateVariantDto {
  @IsOptional() @IsString() @Length(0, 200) name?: string;
  @IsOptional() @IsMoney() costPrice?: string;
  @IsOptional() @IsMoney() salePrice?: string;
  /** Chaîne vide = retirer le prix de gros / promotionnel. */
  @IsOptional() @Matches(/^(\d{1,14}(\.\d{1,4})?)?$/) wholesalePrice?: string;
  @IsOptional() @Matches(/^(\d{1,14}(\.\d{1,4})?)?$/) promoPrice?: string;
  @IsOptional() @IsQuantity() minStock?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
  @Type(() => Number) @IsInt() @Min(1) version!: number;
}

export class AddBarcodeDto {
  @IsString() @Matches(CODE, { message: 'Code-barres invalide' }) code!: string;
}

export class ProductListQuery extends PageQuery {
  @IsOptional() @IsString() @Length(1, 100) q?: string;
  @IsOptional() @IsUUID() categoryId?: string;
  @IsOptional() @IsUUID() brandId?: string;
  @IsOptional() @Matches(/^(true|false)$/) active?: string;
}

export class LookupQuery {
  @IsString() @Length(1, 64) code!: string;
}
