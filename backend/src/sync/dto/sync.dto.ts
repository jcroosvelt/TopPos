import { Type } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsIn,
  IsInt,
  IsISO8601,
  IsObject,
  IsOptional,
  IsUUID,
  Matches,
  Max,
  Min,
  ValidateNested,
} from 'class-validator';

export const SYNC_SCHEMA_VERSION = 1;
export const SYNC_OPERATION_TYPES = ['sale.create'] as const;
/** Colonne `idempotency_key` : 64 caractères au plus. */
export const OPERATION_ID = /^[A-Za-z0-9._:-]{8,64}$/;

export class SyncOperationDto {
  /** UUID/clé générée sur l'appareil : sert de clé d'idempotence côté serveur. */
  @Matches(OPERATION_ID) id!: string;
  @IsIn(SYNC_OPERATION_TYPES) type!: (typeof SYNC_OPERATION_TYPES)[number];
  @IsInt() @Min(1) @Max(SYNC_SCHEMA_VERSION) schemaVersion!: number;
  /** Date de création sur l'appareil (UTC). */
  @IsISO8601() createdAt!: string;
  @IsOptional() @IsUUID() branchId?: string;
  /** Employé qui a saisi la vente, si un responsable l'envoie à sa place (droit `sales.cancel`). */
  @IsOptional() @IsUUID() originalUserId?: string;
  /** Contenu métier, validé selon le type (ex. `CreateSaleDto`). */
  @IsObject() payload!: Record<string, unknown>;
}

export class SyncPushDto {
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(50)
  @ValidateNested({ each: true })
  @Type(() => SyncOperationDto)
  operations!: SyncOperationDto[];
}

export class SyncPullQuery {
  /** Curseur renvoyé par le dernier téléchargement (ISO 8601). Absent = depuis le début. */
  @IsOptional() @IsISO8601() cursor?: string;
  @IsOptional() @Type(() => Number) @IsInt() @Min(1) @Max(500) limit: number = 200;
  /** Dernière opération que l'appareil sait confirmée : inconnue du serveur = données restaurées. */
  @IsOptional() @Matches(OPERATION_ID) lastOp?: string;
  /** Succursale dont on veut les soldes (sinon celle de l'utilisateur). */
  @IsOptional() @IsUUID() branchId?: string;
}
