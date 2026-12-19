import { IsBoolean, IsInt, IsOptional, IsString, Length, Max, Min } from 'class-validator';
import { IsMoney } from '../../common/decimal';
import { PageQuery } from '../../common/pagination';

export class UpdateProgramDto {
  @IsBoolean() enabled!: boolean;
  /** Montant à dépenser pour gagner 1 point (> 0). */
  @IsMoney() spendPerPoint!: string;
  /** Valeur en monnaie d'1 point à l'utilisation (> 0). */
  @IsMoney() pointValue!: string;
}

export class AdjustPointsDto {
  /** Points ajoutés (> 0) ou retirés (< 0) ; jamais 0. */
  @IsInt() @Min(-1_000_000) @Max(1_000_000) points!: number;
  @IsString() @Length(1, 300) note!: string;
  @IsOptional() @IsString() @Length(8, 128) idempotencyKey?: string;
}

export class LoyaltyHistoryQuery extends PageQuery {}
