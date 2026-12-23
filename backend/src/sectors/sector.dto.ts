import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  ArrayUnique,
  IsArray,
  IsBoolean,
  IsIn,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Matches,
  Max,
  Min,
  ValidateIf,
  ValidateNested,
} from 'class-validator';
import { IsMoney, IsQuantity } from '../common/decimal';
import { PageQuery } from '../common/pagination';
import { SalePaymentDto } from '../sales/dto/sales.dto';
import { ISO_DATE } from '../stock/dto/lots.dto';

const CODE = /^[A-Za-z0-9._\-/ ]{1,64}$/;

export class SectorBranchQuery {
  @IsUUID() branchId!: string;
}
export class VersionDto {
  @IsInt() @Min(1) version!: number;
}

// ───────────── Boutique ─────────────

export class OptionAxisDto {
  @IsString() @Length(1, 40) name!: string;
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(50)
  @ArrayUnique()
  @IsString({ each: true })
  @Length(1, 80, { each: true })
  values!: string[];
}

export class VariantMatrixDto {
  /** Caractéristiques croisées, ex. Taille × Couleur (3 au plus, 200 combinaisons au plus). */
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(3)
  @ValidateNested({ each: true })
  @Type(() => OptionAxisDto)
  axes!: OptionAxisDto[];
  @IsMoney() salePrice!: string;
  @IsOptional() @IsMoney() costPrice?: string;
  @IsOptional() @Matches(/^[A-Za-z0-9][A-Za-z0-9._-]{0,30}$/) skuPrefix?: string;
  /** Désactive la variante sans caractéristique créée avec la fiche (refusé si elle a du stock). */
  @IsOptional() @IsBoolean() replaceDefault?: boolean;
}

export class VariantOptionDto {
  @IsString() @Length(1, 40) name!: string;
  @IsString() @Length(1, 80) value!: string;
}

export class SetVariantOptionsDto {
  @IsArray()
  @ArrayMaxSize(6)
  @ValidateNested({ each: true })
  @Type(() => VariantOptionDto)
  options!: VariantOptionDto[];
}

export class MatrixQuery {
  @IsOptional() @IsUUID() branchId?: string;
}

// ───────────── Supermarché ─────────────

export class CreateAisleDto {
  @IsUUID() branchId!: string;
  @Matches(/^[A-Za-z0-9._-]{1,16}$/, { message: 'Code de rayon invalide' }) code!: string;
  @IsString() @Length(1, 120) name!: string;
}
export class UpdateAisleDto extends VersionDto {
  @IsOptional() @IsString() @Length(1, 120) name?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
}
export class AisleProductsDto {
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(500)
  @IsUUID(undefined, { each: true })
  productIds!: string[];
}
export class SetPluDto {
  /** Code article de balance (5 chiffres) ; `null` le retire. */
  @ValidateIf((o: SetPluDto) => o.code !== null)
  @Matches(/^\d{5}$/, { message: 'Code balance : 5 chiffres' })
  code!: string | null;
}
export class ScaleFormatDto {
  @Matches(/^2\d$/, { message: 'Préfixe : 20 à 29' }) prefix!: string;
  @IsInt() @Min(0) @Max(3) decimals!: number;
}
export class SetScaleFormatsDto {
  @IsArray()
  @ArrayMaxSize(10)
  @ValidateNested({ each: true })
  @Type(() => ScaleFormatDto)
  formats!: ScaleFormatDto[];
}

// ───────────── Pharmacie ─────────────

export class LotTrackingDto {
  @IsBoolean() enabled!: boolean;
}
export class LotListQuery extends PageQuery {
  @IsOptional() @IsUUID() branchId?: string;
  @IsOptional() @IsUUID() variantId?: string;
  /** `expired`, `expiring` (sous `days` jours), `blocked` ou `available`. */
  @IsOptional() @IsIn(['expired', 'expiring', 'blocked', 'available']) status?: string;
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(730) days?: number;
  @IsOptional() @IsString() @Length(1, 64) q?: string;
}
export class UpdateLotDto extends VersionDto {
  @IsOptional() @IsBoolean() isBlocked?: boolean;
  /** Obligatoire pour bloquer, débloquer ou corriger une date. */
  @IsString() @Length(3, 300) reason!: string;
  @IsOptional() @Matches(ISO_DATE, { message: 'Date invalide (AAAA-MM-JJ)' }) expiryDate?: string;
}

// ───────────── Quincaillerie et grossiste ─────────────

export class CreateSaleUnitDto {
  @IsUUID() variantId!: string;
  @IsString() @Length(1, 80) name!: string;
  @IsQuantity() factor!: string;
  @IsOptional() @IsMoney() salePrice?: string;
  @IsOptional() @Matches(CODE, { message: 'Code-barres invalide' }) barcode?: string;
}
export class UpdateSaleUnitDto extends VersionDto {
  @IsOptional() @IsString() @Length(1, 80) name?: string;
  /** Chaîne vide : revenir au prix calculé (facteur × prix unitaire). */
  @IsOptional() @Matches(/^(\d{1,14}(\.\d{1,4})?)?$/) salePrice?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
}
export class SaleUnitQuery {
  @IsOptional() @IsUUID() variantId?: string;
}
export class SetMeasureDto {
  @ValidateIf((o: SetMeasureDto) => o.kind !== null)
  @IsIn(['length', 'area'])
  kind!: 'length' | 'area' | null;
}
export class PriceTierDto {
  @IsQuantity() minQuantity!: string;
  @IsMoney() unitPrice!: string;
}
export class SetPriceTiersDto {
  @IsArray()
  @ArrayMaxSize(10)
  @ValidateNested({ each: true })
  @Type(() => PriceTierDto)
  tiers!: PriceTierDto[];
}
export class SetPriceGroupDto {
  @IsIn(['retail', 'wholesale']) priceGroup!: 'retail' | 'wholesale';
}

// ───────────── Restaurant ─────────────

export class CreateTableDto {
  @IsUUID() branchId!: string;
  @IsString() @Length(1, 40) name!: string;
  @IsOptional() @IsString() @Length(1, 80) area?: string;
  @IsOptional() @IsInt() @Min(1) @Max(200) seats?: number;
}
export class UpdateTableDto extends VersionDto {
  @IsOptional() @IsString() @Length(1, 40) name?: string;
  @IsOptional() @IsString() @Length(1, 80) area?: string;
  @IsOptional() @IsInt() @Min(1) @Max(200) seats?: number;
  @IsOptional() @IsBoolean() isActive?: boolean;
}
export class OpenOrderDto {
  @IsUUID() branchId!: string;
  /** Absent = commande à emporter. */
  @IsOptional() @IsUUID() tableId?: string;
  @IsOptional() @IsInt() @Min(1) @Max(500) guests?: number;
  @IsOptional() @IsString() @Length(1, 300) note?: string;
}
export class OrderItemDto {
  /** Identifiant généré par l'appareil : renvoyer la même ligne ne l'ajoute pas deux fois. */
  @IsUUID() id!: string;
  @IsUUID() variantId!: string;
  @IsQuantity() quantity!: string;
  @IsOptional() @IsString() @Length(1, 200) note?: string;
}
export class AddOrderItemsDto {
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(100)
  @ValidateNested({ each: true })
  @Type(() => OrderItemDto)
  items!: OrderItemDto[];
}
export class CancelDto {
  @IsString() @Length(3, 300) reason!: string;
}
export class MoveOrderDto extends VersionDto {
  @IsUUID() tableId!: string;
}
export class OrderListQuery extends PageQuery {
  @IsUUID() branchId!: string;
  @IsOptional() @IsIn(['open', 'closed', 'cancelled']) status?: string;
}
export class BillItemDto {
  @IsUUID() itemId!: string;
  @IsQuantity() quantity!: string;
}
export class BillOrderDto {
  /** Lignes de cette addition ; absent = tout ce qui reste à payer. */
  @IsOptional()
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(200)
  @ValidateNested({ each: true })
  @Type(() => BillItemDto)
  items?: BillItemDto[];

  @IsArray()
  @ArrayMaxSize(10)
  @ValidateNested({ each: true })
  @Type(() => SalePaymentDto)
  payments!: SalePaymentDto[];
  @IsOptional() @IsUUID() customerId?: string;
  @IsOptional() @IsBoolean() onCredit?: boolean;
}
export class TicketQuery {
  @IsUUID() branchId!: string;
}
export class TicketStatusDto extends VersionDto {
  @IsIn(['preparing', 'ready', 'served']) status!: 'preparing' | 'ready' | 'served';
}
