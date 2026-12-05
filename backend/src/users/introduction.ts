import { IsInt, Max, Min } from 'class-validator';

/**
 * The product introduction every account goes through once per version.
 *
 * Raise the version (here and in both clients) to show it to everyone again.
 * A client asks for the version it ships, so an installed app that does not
 * have the new slides yet is never locked out waiting for them.
 */
export const INTRODUCTION_VERSION = 1;
export const INTRODUCTION_SLIDES = 5;

/** `introduction` on the session payload. Older installed apps ignore it. */
export interface IntroductionStatus {
  /** The newest version there is. */
  version: number;
  /** The newest version this account finished; 0 for none. */
  completedVersion: number;
  /** Zero-based slide an unfinished introduction reopens on. */
  step: number;
}

export function introductionStatus(row: {
  introVersion: number | null;
  introStep: number | null;
}): IntroductionStatus {
  return {
    version: INTRODUCTION_VERSION,
    completedVersion: row.introVersion ?? 0,
    step: row.introStep ?? 0,
  };
}

export class IntroductionCompleteDto {
  @IsInt()
  @Min(1)
  @Max(INTRODUCTION_VERSION)
  version!: number;
}

export class IntroductionProgressDto extends IntroductionCompleteDto {
  @IsInt()
  @Min(0)
  @Max(INTRODUCTION_SLIDES - 1)
  step!: number;
}
