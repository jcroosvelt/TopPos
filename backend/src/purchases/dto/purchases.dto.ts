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
import { IsLotList, ISO_DATE, LOT_NUMBER, LotEntryDto } from '../../stock/dto/lots.dto';
import { PageQuery } from '../../common/pagination';

export class PurchaseItemDto {
  @IsUUID() variantId!: string;
  @IsQuantity() quantity!: string;
  /** Coût unitaire d'achat (≥ 0). */
  @IsMoney() unitCost!: string;
  /** Lots reçus (obligatoires si l'article est suivi par lots) ; leur somme égale la quantité. */
  @IsOptional() @IsLotList() lots?: LotEntryDto[];
}

export class PurchasePaymentDto {
  @IsUUID() accountId!: string;
  @IsMoney() amount!: string;
  /** Devise étrangère (ISO 4217) ; absente = devise de base. Converti au dernier taux. */
  @IsOptional() @Matches(/^[A-Z]{3}$/) currency?: string;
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

export class PurchaseReturnItemDto {
  @IsUUID() variantId!: string;
  @IsQuantity() quantity!: string;
  /** Lot rendu ; à défaut, les lots reçus par cet achat, puis le premier périmé. */
  @IsOptional() @IsUUID() lotId?: string;
}

/** Retour de marchandises au fournisseur (partiel). */
export class CreatePurchaseReturnDto {
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(200)
  @ValidateNested({ each: true })
  @Type(() => PurchaseReturnItemDto)
  items!: PurchaseReturnItemDto[];

  @IsString() @Length(1, 300) reason!: string;

  /** Compte crédité si le fournisseur rembourse (au-delà de la dette effacée). */
  @IsOptional() @IsUUID() refundAccountId?: string;
}

/** Annulation d'un achat : retour de toutes les quantités restantes. */
export class VoidPurchaseDto {
  @IsString() @Length(1, 300) reason!: string;
  @IsOptional() @IsUUID() refundAccountId?: string;
}

export class PayPurchaseDto {
  @IsUUID() accountId!: string;
  @IsMoney() amount!: string;
  @IsOptional() @Matches(/^[A-Z]{3}$/) currency?: string;
  @IsOptional() @IsString() @Length(1, 300) note?: string;
}

export class PurchaseListQuery extends PageQuery {
  @IsOptional() @IsUUID() supplierId?: string;
  @IsOptional() @IsUUID() branchId?: string;
  @IsOptional() @Matches(/^\d{4}-\d{2}-\d{2}$/) from?: string;
  @IsOptional() @Matches(/^\d{4}-\d{2}-\d{2}$/) to?: string;
}

export class CreatePurchaseOrderDto {
  @IsUUID() supplierId!: string;
  @IsUUID() branchId!: string;
  @IsOptional() @Matches(/^\d{4}-\d{2}-\d{2}$/) expectedDate?: string;
  @IsOptional() @IsString() @Length(1, 300) note?: string;

  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(200)
  @ValidateNested({ each: true })
  @Type(() => PurchaseItemDto)
  items!: PurchaseItemDto[];
}

export class ReceivedLotDto {
  @IsUUID() variantId!: string;
  @Matches(LOT_NUMBER, { message: 'Numéro de lot invalide' }) lotNumber!: string;
  @Matches(ISO_DATE, { message: 'Date de péremption invalide (AAAA-MM-JJ)' }) expiryDate!: string;
  @IsQuantity() quantity!: string;
}

/** Réception d'un bon de commande : devient un achat (stock, dette, paiements éventuels). */
export class ReceivePurchaseOrderDto {
  @IsOptional() @IsString() @Length(1, 80) invoiceRef?: string;
  @IsOptional() @IsString() @Length(1, 300) note?: string;

  @IsOptional()
  @IsArray()
  @ArrayMaxSize(10)
  @ValidateNested({ each: true })
  @Type(() => PurchasePaymentDto)
  payments?: PurchasePaymentDto[];

  /** Lots reçus, pour les articles suivis par lots. */
  @IsOptional()
  @IsArray()
  @ArrayMaxSize(500)
  @ValidateNested({ each: true })
  @Type(() => ReceivedLotDto)
  lots?: ReceivedLotDto[];

  @IsOptional() @IsBoolean() updateCostPrice?: boolean;
}

export class PurchaseOrderListQuery extends PageQuery {
  @IsOptional() @IsUUID() supplierId?: string;
  @IsOptional() @IsUUID() branchId?: string;
  @IsOptional() @Matches(/^(draft|ordered|received|cancelled)$/) status?: string;
}
