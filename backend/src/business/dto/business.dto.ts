import { Type } from 'class-transformer';
import { IsInt, IsOptional, IsString, Length, Matches, Min } from 'class-validator';

export class UpdateBusinessDto {
  @IsOptional() @IsString() @Length(1, 200) name?: string;
  @IsOptional() @IsString() @Length(1, 200) tradeName?: string;
  @IsOptional() @IsString() @Length(1, 64) timezone?: string;
  @IsOptional()
  @IsString()
  @Matches(/^[a-z]{2}(-[A-Z]{2})?$/, { message: 'Locale invalide' })
  locale?: string;

  @Type(() => Number)
  @IsInt()
  @Min(1)
  version!: number;
}
