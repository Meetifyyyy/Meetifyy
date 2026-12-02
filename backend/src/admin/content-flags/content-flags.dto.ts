import { Transform } from 'class-transformer';
import {
  ArrayMaxSize,
  ArrayMinSize,
  IsArray,
  IsBoolean,
  IsEnum,
  IsIn,
  IsOptional,
  IsString,
  IsUUID,
  MaxLength,
} from 'class-validator';
import { ModerationDecision } from '@prisma/client';

const trim = ({ value }: { value: unknown }): unknown =>
  typeof value === 'string' ? value.trim() : value;

/** A reviewer's decision on one flag. */
export class ContentFlagDecisionDto {
  @IsEnum(ModerationDecision)
  decision!: ModerationDecision;

  /** Internal: kept on the flag and the audit log, never shown to the user. */
  @IsOptional()
  @IsString()
  @MaxLength(1000)
  @Transform(trim)
  note?: string;

  /** Shown to the author in the removal or warning notice. */
  @IsOptional()
  @IsString()
  @MaxLength(500)
  @Transform(trim)
  noteToAuthor?: string;

  /**
   * With REMOVED: also delete the stored image files. Irreversible; for
   * material that must not be kept.
   */
  @IsOptional()
  @IsBoolean()
  purgeMedia?: boolean;

  /** With WARNED or SUSPENDED: also take the content down. */
  @IsOptional()
  @IsBoolean()
  alsoRemove?: boolean;
}

export const BULK_DECISIONS = [
  ModerationDecision.DISMISSED,
  ModerationDecision.REMOVED,
] as const;

/** The same decision on several open flags. */
export class BulkContentFlagDto {
  @IsArray()
  @ArrayMinSize(1)
  @ArrayMaxSize(100)
  @IsUUID('all', { each: true })
  ids!: string[];

  @IsIn(BULK_DECISIONS)
  decision!: (typeof BULK_DECISIONS)[number];

  @IsOptional()
  @IsString()
  @MaxLength(1000)
  @Transform(trim)
  note?: string;
}

export const REPORT_CONTENT_ACTIONS = ['REMOVE', 'RESTORE', 'WARN'] as const;
export type ReportContentAction = (typeof REPORT_CONTENT_ACTIONS)[number];

/** Acting on the content a user report is about. */
export class ReportContentActionDto {
  @IsIn(REPORT_CONTENT_ACTIONS)
  action!: ReportContentAction;

  @IsOptional()
  @IsString()
  @MaxLength(500)
  @Transform(trim)
  noteToAuthor?: string;

  @IsOptional()
  @IsString()
  @MaxLength(1000)
  @Transform(trim)
  note?: string;

  /** Saved on the report as its resolution, as Resolve would. */
  @IsOptional()
  @IsString()
  @MaxLength(500)
  @Transform(trim)
  resolution?: string;

  /** The report's internal notes, saved with the action. */
  @IsOptional()
  @IsString()
  @MaxLength(2000)
  internalNotes?: string;
}
