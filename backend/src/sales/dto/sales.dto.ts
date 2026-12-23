import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsBoolean,
  IsEnum,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Matches,
  Max,
  Min,
  ValidateNested,
} from 'class-validator';
import { IsMoney, IsQuantity, IsRate } from '../../common/decimal';
import { PageQuery } from '../../common/pagination';

export enum PriceTier {
  retail = 'retail',
  wholesale = 'wholesale',
}

export enum PaymentKindDto {
  cash = 'cash',
  card = 'card',
  mobile = 'mobile',
  transfer = 'transfer',
  other = 'other',
}

/** Découpe (extension quincaillerie) : `quantity` = longueur × largeur éventuelle × pièces. */
export class CutDto {
  @IsQuantity() length!: string;
  @IsOptional() @IsQuantity() width?: string;
  @IsInt() @Min(1) @Max(10000) pieces!: number;
}

export class SaleLineDto {
  @IsUUID() variantId!: string;
  /** Toujours en unité de base, y compris pour un conditionnement ou une découpe. */
  @IsQuantity() quantity!: string;
  @IsOptional() @IsEnum(PriceTier) priceTier?: PriceTier;
  /** Remise en montant sur la ligne (exige `sales.discount`). Exclusive avec `discountPercent`. */
  @IsOptional() @IsMoney() discountAmount?: string;
  @IsOptional() @IsRate() discountPercent?: string;
  /** Conditionnement vendu (extensions quincaillerie et grossiste). */
  @IsOptional() @IsUUID() saleUnitId?: string;
  @IsOptional() @ValidateNested() @Type(() => CutDto) cut?: CutDto;
}

export class SalePaymentDto {
  @IsUUID() methodId!: string;
  /** Montant remis par le client avec ce moyen (2 décimales maximum), dans `currency` si fournie. */
  @IsMoney() amount!: string;
  /** Devise étrangère du paiement (ISO 4217) ; absente = devise de base. Converti au dernier taux. */
  @IsOptional() @Matches(/^[A-Z]{3}$/) currency?: string;
}

export class CreateSaleDto {
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(200)
  @ValidateNested({ each: true })
  @Type(() => SaleLineDto)
  lines!: SaleLineDto[];

  /** Au moins un paiement, sauf vente à crédit (`onCredit`) où le solde restant devient une créance. */
  @IsArray()
  @ArrayMaxSize(10)
  @ValidateNested({ each: true })
  @Type(() => SalePaymentDto)
  payments!: SalePaymentDto[];

  /** Client rattaché à la vente (obligatoire pour une vente à crédit). */
  @IsOptional() @IsUUID() customerId?: string;

  /** Autorise un paiement partiel ou nul : le reste est inscrit au compte du client (`sales.credit`). */
  @IsOptional() @IsBoolean() onCredit?: boolean;

  @IsOptional() @IsString() @Length(1, 300) note?: string;
}

export class SaleListQuery extends PageQuery {
  @IsOptional() @IsUUID() branchId?: string;
  @IsOptional() @IsUUID() sessionId?: string;
  @IsOptional() @Matches(/^(completed|voided)$/) status?: string;
  @IsOptional() @Matches(/^\d{4}-\d{2}-\d{2}$/) from?: string;
  @IsOptional() @Matches(/^\d{4}-\d{2}-\d{2}$/) to?: string;
}

export class VoidSaleDto {
  @IsString() @Length(3, 300) reason!: string;
}

export class ReturnLineDto {
  @IsUUID() saleLineId!: string;
  @IsQuantity() quantity!: string;
}

export class CreateReturnDto {
  @IsString() @Length(3, 300) reason!: string;
  @IsUUID() refundMethodId!: string;
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(200)
  @ValidateNested({ each: true })
  @Type(() => ReturnLineDto)
  lines!: ReturnLineDto[];
}

export class OpenSessionDto {
  @IsUUID() branchId!: string;
  @IsMoney() openingFloat!: string;
}

export enum ManualCashType {
  deposit = 'deposit',
  withdrawal = 'withdrawal',
  expense = 'expense',
}

export class CashMovementDto {
  @IsEnum(ManualCashType) type!: ManualCashType;
  @IsMoney() amount!: string;
  @IsString() @Length(3, 300) reason!: string;
}

export class CloseSessionDto {
  @IsMoney() countedCash!: string;
  @IsOptional() @IsString() @Length(1, 300) note?: string;
}

export class SessionListQuery extends PageQuery {
  @IsOptional() @IsUUID() branchId?: string;
  @IsOptional() @Matches(/^(open|closed)$/) status?: string;
}

export class CurrentSessionQuery {
  @IsOptional() @IsUUID() branchId?: string;
}

export class CreatePaymentMethodDto {
  @Matches(/^[a-z0-9_]{2,32}$/) code!: string;
  @IsString() @Length(1, 80) name!: string;
  @IsEnum(PaymentKindDto) kind!: PaymentKindDto;
}

export class UpdatePaymentMethodDto {
  @IsInt() @Min(1) version!: number;
  @IsOptional() @IsString() @Length(1, 80) name?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
}
