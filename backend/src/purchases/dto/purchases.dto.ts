import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsBoolean,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Matches,
  ValidateNested,
} from 'class-validator';
import { IsMoney, IsQuantity } from '../../common/decimal';
import { PageQuery } from '../../common/pagination';

export class PurchaseItemDto {
  @IsUUID() variantId!: string;
  @IsQuantity() quantity!: string;
  /** Coût unitaire d'achat (≥ 0). */
  @IsMoney() unitCost!: string;
}

export class PurchasePaymentDto {
  @IsUUID() accountId!: string;
  @IsMoney() amount!: string;
}

export class CreatePurchaseDto {
  @IsUUID() supplierId!: string;
  @IsUUID() branchId!: string;
  @IsOptional() @IsString() @Length(1, 80) invoiceRef?: string;
  @IsOptional() @IsString() @Length(1, 300) note?: string;

  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(200)
  @ValidateNested({ each: true })
  @Type(() => PurchaseItemDto)
  items!: PurchaseItemDto[];

  /** Paiements effectués à la réception (optionnels) ; le reste devient une dette fournisseur. */
  @IsOptional()
  @IsArray()
  @ArrayMaxSize(10)
  @ValidateNested({ each: true })
  @Type(() => PurchasePaymentDto)
  payments?: PurchasePaymentDto[];

  /** Met à jour le prix de revient des articles avec le coût de cet achat (tracé à l'audit). */
  @IsOptional() @IsBoolean() updateCostPrice?: boolean;
}

export class PayPurchaseDto {
  @IsUUID() accountId!: string;
  @IsMoney() amount!: string;
  @IsOptional() @IsString() @Length(1, 300) note?: string;
}

export class PurchaseListQuery extends PageQuery {
  @IsOptional() @IsUUID() supplierId?: string;
  @IsOptional() @IsUUID() branchId?: string;
  @IsOptional() @Matches(/^\d{4}-\d{2}-\d{2}$/) from?: string;
  @IsOptional() @Matches(/^\d{4}-\d{2}-\d{2}$/) to?: string;
}
