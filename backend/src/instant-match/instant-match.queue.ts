/** The Instant Match job queue and its job names. Kept apart from the
 *  processor so services can schedule jobs without importing it (and,
 *  through it, InstantMatchService). */
export const INSTANT_MATCH_QUEUE = 'instant-match';
export const JOB_EXPIRE_STALE = 'expire-stale';
export const JOB_EXPIRE_REQUEST = 'expire-request';
/** One "someone is looking for an Instant Match" fan-out (alerts/). */
export const JOB_SEARCH_ALERT = 'search-alert';
