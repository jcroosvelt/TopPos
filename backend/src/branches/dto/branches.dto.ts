import { Type } from 'class-transformer';
import { IsBoolean, IsInt, IsOptional, IsString, Length, Matches, Min } from 'class-validator';

export class CreateBranchDto {
  @IsString()
  @Matches(/^[A-Za-z0-9_-]{1,32}$/, {
    message: 'Code invalide (lettres, chiffres, - et _, 32 max)',
  })
  code!: string;

  @IsString()
  @Length(1, 200)
  name!: string;
}

export class UpdateBranchDto {
  @IsOptional()
  @IsString()
  @Length(1, 200)
  name?: string;

  @IsOptional()
  @IsBoolean()
  isActive?: boolean;

  /** Version lue par le client : protège contre l'écrasement d'une modification concurrente. */
  @Type(() => Number)
  @IsInt()
  @Min(1)
  version!: number;
}
