import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsEnum,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Matches,
  ValidateNested,
} from 'class-validator';
import { PageQuery } from '../../common/pagination';
import { IsMoney, IsQuantity } from '../../common/decimal';
import { IsLotList, LotEntryDto } from './lots.dto';

/** Types de mouvements saisissables à la main (`count_correction` n'est produit que par un inventaire). */
export enum ManualMovementType {
  initial = 'initial',
  receipt = 'receipt',
  issue = 'issue',
  adjustment = 'adjustment',
  loss = 'loss',
  damage = 'damage',
}

export enum AdjustmentDirection {
  increase = 'increase',
  decrease = 'decrease',
}

export class CreateMovementDto {
  @IsUUID() branchId!: string;
  @IsUUID() variantId!: string;
  @IsEnum(ManualMovementType) type!: ManualMovementType;

  /** Quantité POSITIVE ; le sens est donné par le type (ou `direction` pour un ajustement). */
  @IsQuantity() quantity!: string;

  /** Obligatoire pour `adjustment`. */
  @IsOptional() @IsEnum(AdjustmentDirection) direction?: AdjustmentDirection;

  @IsOptional() @IsMoney() unitCost?: string;

  /** Motif : obligatoire pour ajustement, perte et casse. */
  @IsOptional() @IsString() @Length(1, 300) reason?: string;
  @IsOptional() @IsString() @Length(1, 100) reference?: string;

  /** Lots d'une entrée (obligatoires si l'article est suivi par lots). */
  @IsOptional() @IsLotList() lots?: LotEntryDto[];
  /** Lot précis d'une sortie ; à défaut, premier périmé premier sorti. */
  @IsOptional() @IsUUID() lotId?: string;
}

export class MovementListQuery extends PageQuery {
  @IsOptional() @IsUUID() branchId?: string;
  @IsOptional() @IsUUID() variantId?: string;
  @IsOptional() @IsEnum(ManualMovementType) type?: ManualMovementType;
}

export class BalanceQuery extends PageQuery {
  @IsOptional() @IsUUID() branchId?: string;
  @IsOptional() @IsUUID() variantId?: string;
}

export class BranchQuery {
  @IsUUID() branchId!: string;
}

export class OpenCountDto {
  @IsUUID() branchId!: string;
  @IsOptional() @IsString() @Length(1, 300) note?: string;
}

export class CountItemDto {
  @IsUUID() variantId!: string;
  @IsQuantity() countedQty!: string;
}

export class SetCountItemsDto {
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(500)
  @ValidateNested({ each: true })
  @Type(() => CountItemDto)
  items!: CountItemDto[];
}

export class CountListQuery extends PageQuery {
  @IsOptional() @IsUUID() branchId?: string;
  @IsOptional() @Matches(/^(open|closed|cancelled)$/) status?: string;
}

export const IDEMPOTENCY_KEY = /^[A-Za-z0-9._:-]{8,128}$/;
