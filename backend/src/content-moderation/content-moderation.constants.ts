export const CONTENT_MODERATION_QUEUE = 'content-moderation';

export const JOB_CHECK_TEXT = 'check-text';
export const JOB_CHECK_IMAGE = 'check-image';

/**
 * A queued check retries while the providers are down, then records what the
 * rules alone found so nothing is lost: about 30 s, 1 min, 2 min, 4 min.
 */
export const CHECK_ATTEMPTS = 5;
export const CHECK_BACKOFF_MS = 30_000;

/** Kept short: the processor only needs it for one provider call. */
export const IMAGE_URL_TTL_SECONDS = 300;

/** How much of the content a flag keeps as a snapshot for the reviewer. */
export const EXCERPT_MAX_CHARS = 500;

/**
 * Worker throughput. OpenAI rate-limits the moderation endpoint by account
 * tier; a few a second is far above Meetifyy's volume and far below any
 * tier's limit.
 */
export const WORKER_CONCURRENCY = 2;
export const WORKER_RATE_MAX = 5;
export const WORKER_RATE_WINDOW_MS = 1_000;
