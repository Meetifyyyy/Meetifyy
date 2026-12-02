import { ModerationTargetType, ReportPriority } from '@prisma/client';
import {
  MODERATION_CATEGORIES,
  mergeScores,
  type CategoryScores,
  type ModerationCategory,
} from './content-moderation.categories';
import type { ProviderVerdict } from './providers/provider.types';

/**
 * What the policy concludes. A person reviews every non-ALLOW outcome; only
 * BLOCK and HIDE act before they do, and only when the mode is `enforce`.
 *
 *   ALLOW  nothing worth a person's time
 *   FLAG   publish, and put it in the admin queue
 *   HIDE   publish to the author only, pending review (confessions only)
 *   BLOCK  never publish (sexual content involving minors; explicit images)
 */
export type PolicyAction = 'ALLOW' | 'FLAG' | 'HIDE' | 'BLOCK';

export type ContentKind = 'text' | 'image';

export interface PolicyDecision {
  action: PolicyAction;
  /** Null exactly when the action is ALLOW. */
  severity: ReportPriority | null;
  topCategory: ModerationCategory | null;
  /** Every category at or over its flag threshold, highest score first. */
  flagged: ModerationCategory[];
  scores: CategoryScores;
  /** True when self-harm was flagged: the author is shown a helpline. */
  selfHarm: boolean;
}

interface Threshold {
  /** At or over this, a person should look. */
  flag: number;
  /** At or over this, the finding is HIGH (and a confession is hidden). */
  high: number;
}

/** Above any possible score: the category never triggers on this surface. */
const NEVER = 1.01;

/**
 * Starting thresholds. To be re-set from the Hinglish evaluation set (plan,
 * phase 4) before `enforce` is switched on; until then they only decide what
 * reaches the admin queue.
 */
export const BASE_THRESHOLDS: Readonly<Record<ModerationCategory, Threshold>> =
  {
    SEXUAL: { flag: 0.5, high: 0.8 },
    // Any signal at all is HIGH.
    SEXUAL_MINORS: { flag: 0.2, high: 0.2 },
    HARASSMENT: { flag: 0.5, high: 0.85 },
    HATE: { flag: 0.4, high: 0.8 },
    VIOLENCE: { flag: 0.5, high: 0.85 },
    SELF_HARM: { flag: 0.4, high: 0.7 },
    ILLICIT: { flag: 0.6, high: 0.9 },
    // A phone number in a post selling a book is normal; see confessions below.
    DOXXING: { flag: NEVER, high: NEVER },
    SPAM: { flag: 0.6, high: NEVER },
  };

/** Blocked before publishing, on every surface, when enforcing. */
export const BLOCK_SEXUAL_MINORS_AT = 0.5;
/** Explicit sexual images are blocked; sexual text is only ever flagged. */
export const BLOCK_SEXUAL_IMAGE_AT = 0.9;

/**
 * Confessions are anonymous, so moderation is the only accountability they
 * have: everything is flagged sooner (HIGH stays where it is, so ordinary
 * swearing is reviewed rather than hidden), and personal details count.
 */
const CONFESSION_FLAG_FACTOR = 0.8;
const CONFESSION_DOXXING: Threshold = { flag: 0.5, high: 0.7 };

export function thresholdsFor(
  targetType: ModerationTargetType,
): Record<ModerationCategory, Threshold> {
  if (targetType !== ModerationTargetType.CONFESSION)
    return { ...BASE_THRESHOLDS };
  const out = {} as Record<ModerationCategory, Threshold>;
  for (const category of MODERATION_CATEGORIES) {
    const base = BASE_THRESHOLDS[category];
    out[category] = {
      flag: base.flag >= NEVER ? NEVER : base.flag * CONFESSION_FLAG_FACTOR,
      high: base.high,
    };
  }
  out.DOXXING = CONFESSION_DOXXING;
  return out;
}

export function decide(
  targetType: ModerationTargetType,
  kind: ContentKind,
  verdicts: readonly ProviderVerdict[],
): PolicyDecision {
  const scores = mergeScores(verdicts.map((v) => v.scores));
  const thresholds = thresholdsFor(targetType);

  const flagged = MODERATION_CATEGORIES.filter(
    (c) => scores[c] >= thresholds[c].flag,
  ).sort((a, b) => scores[b] - scores[a]);

  if (flagged.length === 0) {
    return {
      action: 'ALLOW',
      severity: null,
      topCategory: null,
      flagged,
      scores,
      selfHarm: false,
    };
  }

  const selfHarm = flagged.includes('SELF_HARM');
  const block =
    scores.SEXUAL_MINORS >= BLOCK_SEXUAL_MINORS_AT ||
    (kind === 'image' && scores.SEXUAL >= BLOCK_SEXUAL_IMAGE_AT);

  const high = flagged.some((c) => scores[c] >= thresholds[c].high);
  let severity: ReportPriority = high
    ? ReportPriority.HIGH
    : ReportPriority.MEDIUM;
  if (block) severity = ReportPriority.CRITICAL;

  // Hiding a confession is for content that harms others. A confession about
  // self-harm stays up and goes to a person; hiding it helps nobody.
  const hideable = flagged.some(
    (c) => c !== 'SELF_HARM' && scores[c] >= thresholds[c].high,
  );

  let action: PolicyAction = 'FLAG';
  if (block) action = 'BLOCK';
  else if (targetType === ModerationTargetType.CONFESSION && hideable)
    action = 'HIDE';

  return {
    action,
    severity,
    topCategory: flagged[0],
    flagged,
    scores,
    selfHarm,
  };
}
