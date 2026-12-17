import { ArrayMaxSize, ArrayUnique, IsArray, IsIn, IsString, Length } from 'class-validator';
import { PERMISSIONS } from '../../access/catalog';

export class CreateRoleDto {
  @IsString()
  @Length(2, 120)
  name!: string;

  @IsArray()
  @ArrayUnique()
  @ArrayMaxSize(PERMISSIONS.length)
  @IsIn([...PERMISSIONS], { each: true })
  permissions!: string[];
}

export class SetRolePermissionsDto {
  @IsArray()
  @ArrayUnique()
  @ArrayMaxSize(PERMISSIONS.length)
  @IsIn([...PERMISSIONS], { each: true })
  permissions!: string[];
}
