import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsOptional,
  IsString,
  IsUUID,
  Length,
  ValidateNested,
} from 'class-validator';
import { IsQuantity } from '../../common/decimal';
import { PageQuery } from '../../common/pagination';

export class TransferItemDto {
  @IsUUID() variantId!: string;
  @IsQuantity() quantity!: string;
}

export class CreateTransferDto {
  @IsUUID() fromBranchId!: string;
  @IsUUID() toBranchId!: string;
  @IsOptional() @IsString() @Length(1, 300) note?: string;

  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(200)
  @ValidateNested({ each: true })
  @Type(() => TransferItemDto)
  items!: TransferItemDto[];
}

export class TransferListQuery extends PageQuery {
  @IsOptional() @IsUUID() branchId?: string;
}
