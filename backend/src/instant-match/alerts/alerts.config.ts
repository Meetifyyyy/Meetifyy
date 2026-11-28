/**
 * Instant Match search alerts — every tunable number in one place, as
 * literals for the same reason as `matching.config.ts`: a reviewed commit, not
 * a per-environment knob.
 */
export const ALERTS = {
  enabled: true,

  /**
   * How long after a search starts its alert goes out. Most pairings on a
   * busy queue happen on the join itself; telling people about a search that
   * was over before their phone buzzed is the one thing this must not do.
   */
  delayMs: 8_000,

  /** A searcher alerts others at most once in this long, however often they
   *  cancel and search again. */
  searcherCooldownSecs: 30 * 60,
  /** The same person's searches reach the same follower at most this often. */
  pairCooldownSecs: 6 * 60 * 60,
  /** At most one anonymous college alert per recipient in this long. */
  collegeCooldownSecs: 4 * 60 * 60,
  /** At most one alert of either kind per recipient in this long. */
  anyCooldownSecs: 20 * 60,

  /** Followers read per alert, most recently active first. */
  followerLimit: 500,
  /**
   * College members told per alert, most recently active first, and only
   * those seen within `collegeActiveWithinMs`: a campus can have thousands,
   * and the ones who are around are the ones who can actually join.
   */
  collegeLimit: 200,
  collegeActiveWithinMs: 14 * 24 * 60 * 60 * 1000,
} as const;
