import {
  IsEnum,
  IsBoolean,
  IsInt,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  Matches,
  Min,
} from 'class-validator';
import { IsMoney } from '../../common/decimal';
import { PageQuery } from '../../common/pagination';

export enum AccountKind {
  cash = 'cash',
  bank = 'bank',
  mobile = 'mobile',
  other = 'other',
}

const DATE = /^\d{4}-\d{2}-\d{2}$/;

export class CreateAccountDto {
  @IsString() @Length(1, 120) name!: string;
  @IsEnum(AccountKind) kind!: AccountKind;
  /** Solde d'ouverture (≥ 0, 2 décimales max), figé à la création : les écarts passent par des mouvements. */
  @IsOptional() @IsMoney() openingBalance?: string;
}

export class UpdateAccountDto {
  @IsInt() @Min(1) version!: number;
  @IsOptional() @IsString() @Length(1, 120) name?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
}

export class CreateCategoryDto {
  @IsString() @Length(1, 120) name!: string;
}

export class UpdateCategoryDto {
  @IsOptional() @IsString() @Length(1, 120) name?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
}

export class CreateExpenseDto {
  @IsUUID() categoryId!: string;
  @IsUUID() accountId!: string;
  @IsMoney() amount!: string;
  /** Devise étrangère (ISO 4217) ; absente = devise de base. Converti au dernier taux. */
  @IsOptional() @Matches(/^[A-Z]{3}$/) currency?: string;
  @IsString() @Length(1, 300) description!: string;
  /** AAAA-MM-JJ ; défaut : aujourd'hui. */
  @IsOptional() @Matches(DATE) expenseDate?: string;
  @IsOptional() @IsUUID() branchId?: string;
}

export class VoidExpenseDto {
  @IsString() @Length(3, 300) reason!: string;
}

export class ExpenseListQuery extends PageQuery {
  @IsOptional() @Matches(DATE) from?: string;
  @IsOptional() @Matches(DATE) to?: string;
  @IsOptional() @IsUUID() categoryId?: string;
  @IsOptional() @Matches(/^(recorded|voided)$/) status?: string;
}

export class SummaryQuery {
  @IsOptional() @Matches(DATE) from?: string;
  @IsOptional() @Matches(DATE) to?: string;
  @IsOptional() @IsUUID() branchId?: string;
}

export class CreateTransferDto {
  @IsUUID() fromAccountId!: string;
  @IsUUID() toAccountId!: string;
  @IsMoney() amount!: string;
  @IsOptional() @IsString() @Length(1, 300) note?: string;
}
