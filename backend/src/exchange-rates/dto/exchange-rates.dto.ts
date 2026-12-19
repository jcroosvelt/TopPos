import { IsOptional, IsString, Length, Matches } from 'class-validator';
import { PageQuery } from '../../common/pagination';

export class CreateRateDto {
  /** Devise étrangère (ISO 4217, 3 lettres majuscules) ; jamais la devise de base. */
  @Matches(/^[A-Z]{3}$/, { message: 'Devise invalide (code ISO à 3 lettres majuscules).' })
  currency!: string;
  /** Unités de devise de base pour 1 unité de devise étrangère (> 0, 8 décimales maximum). */
  @Matches(/^\d{1,10}(\.\d{1,8})?$/, { message: 'Taux invalide (décimal positif, 8 décimales).' })
  rate!: string;
  @IsOptional() @IsString() @Length(1, 300) note?: string;
}

export class RateHistoryQuery extends PageQuery {
  @IsOptional()
  @Matches(/^[A-Z]{3}$/)
  currency?: string;
}
