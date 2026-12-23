import { Type } from 'class-transformer';
import { ArrayMaxSize, ArrayMinSize, IsArray, Matches, ValidateNested } from 'class-validator';
import { applyDecorators } from '@nestjs/common';
import { IsQuantity } from '../../common/decimal';

export const LOT_NUMBER = /^[A-Za-z0-9][A-Za-z0-9._\-/ ]{0,63}$/;
export const ISO_DATE = /^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/;

/** Part d'une entrée de stock portant un même numéro de lot (articles suivis par lots). */
export class LotEntryDto {
  @Matches(LOT_NUMBER, { message: 'Numéro de lot invalide' }) lotNumber!: string;
  /** Dernier jour d'utilisation (AAAA-MM-JJ). */
  @Matches(ISO_DATE, { message: 'Date de péremption invalide (AAAA-MM-JJ)' }) expiryDate!: string;
  @IsQuantity() quantity!: string;
}

export const IsLotList = () =>
  applyDecorators(
    IsArray(),
    ArrayMinSize(1),
    ArrayMaxSize(50),
    ValidateNested({ each: true }),
    Type(() => LotEntryDto),
  );
