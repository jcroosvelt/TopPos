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
import { IsMoney } from '../../common/decimal';
import { PageQuery } from '../../common/pagination';

export class CreateCustomerDto {
  @IsString() @Length(1, 200) name!: string;
  @IsOptional() @IsString() @Length(1, 40) phone?: string;
  @IsOptional() @IsEmail() email?: string;
  @IsOptional() @IsString() @Length(1, 300) address?: string;
  @IsOptional() @IsString() @Length(1, 1000) notes?: string;
  /** 0 (défaut) = aucun crédit autorisé. */
  @IsOptional() @IsMoney() creditLimit?: string;
}

export class UpdateCustomerDto {
  @IsInt() @Min(1) version!: number;
  @IsOptional() @IsString() @Length(1, 200) name?: string;
  @IsOptional() @IsString() @Length(1, 40) phone?: string;
  @IsOptional() @IsEmail() email?: string;
  @IsOptional() @IsString() @Length(1, 300) address?: string;
  @IsOptional() @IsString() @Length(1, 1000) notes?: string;
  @IsOptional() @IsMoney() creditLimit?: string;
  @IsOptional() @IsBoolean() isActive?: boolean;
}

export class CustomerListQuery extends PageQuery {
  @IsOptional() @IsString() @Length(1, 100) q?: string;
  @IsOptional() @Matches(/^(true|false)$/) activeOnly?: string;
}

export class CustomerPaymentDto {
  @IsMoney() amount!: string;
  @IsUUID() methodId!: string;
  /** Obligatoire pour un moyen non espèces : compte de trésorerie crédité. */
  @IsOptional() @IsUUID() accountId?: string;
  @IsOptional() @IsString() @Length(1, 300) note?: string;
}
