/**
 * The one category set the rest of the module speaks.
 *
 * Each provider has its own names and scales (OpenAI: 13 categories scored
 * 0–1; Azure: 4 categories with 0–7 severity levels; our rules: whatever they
 * match). Providers translate into this set and a 0–1 score, so the policy has
 * one table of thresholds and the admin portal one set of labels.
 */
export const MODERATION_CATEGORIES = [
  'SEXUAL',
  'SEXUAL_MINORS',
  'HARASSMENT',
  'HATE',
  'VIOLENCE',
  'SELF_HARM',
  'ILLICIT',
  'DOXXING',
  'SPAM',
] as const;

export type ModerationCategory = (typeof MODERATION_CATEGORIES)[number];

export type CategoryScores = Record<ModerationCategory, number>;

export function emptyScores(): CategoryScores {
  return {
    SEXUAL: 0,
    SEXUAL_MINORS: 0,
    HARASSMENT: 0,
    HATE: 0,
    VIOLENCE: 0,
    SELF_HARM: 0,
    ILLICIT: 0,
    DOXXING: 0,
    SPAM: 0,
  };
}

/** A score clamped to 0–1; anything that is not a finite number is 0. */
export function clampScore(value: unknown): number {
  if (typeof value !== 'number' || !Number.isFinite(value)) return 0;
  return Math.min(1, Math.max(0, value));
}

/** The highest score per category across several sets. */
export function mergeScores(sets: readonly CategoryScores[]): CategoryScores {
  const merged = emptyScores();
  for (const set of sets) {
    for (const category of MODERATION_CATEGORIES) {
      merged[category] = Math.max(merged[category], set[category]);
    }
  }
  return merged;
}
