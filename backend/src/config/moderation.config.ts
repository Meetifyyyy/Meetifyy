import { int, invariant, oneOf, str, url } from './env';
import { positiveOr } from './features.config';

/**
 * Automated content moderation. See src/content-moderation/.
 *
 *   off      nothing is classified (the default, so an unconfigured
 *            environment behaves exactly as before)
 *   shadow   everything is classified and every finding reaches the admin
 *            portal, but nothing is ever blocked or hidden automatically
 *   enforce  the policy's automatic actions apply (block the worst, hide
 *            high-severity confessions); everything else still waits for a
 *            person
 *
 * Keys are per environment and created fresh for each one; never copy a key
 * from one environment into another.
 */
export const MODERATION_MODES = ['off', 'shadow', 'enforce'] as const;
export type ModerationMode = (typeof MODERATION_MODES)[number];

const mode: ModerationMode =
  oneOf('CONTENT_MODERATION_MODE', MODERATION_MODES) || 'off';
const openaiApiKey = str('OPENAI_API_KEY');
// The portal shows the endpoint with a trailing slash; requests append
// "/contentsafety/...", so it is dropped here.
const azureEndpoint = url('AZURE_CONTENT_SAFETY_ENDPOINT').replace(/\/+$/, '');
const azureKey = str('AZURE_CONTENT_SAFETY_KEY');

invariant(
  Boolean(azureEndpoint) === Boolean(azureKey),
  'AZURE_CONTENT_SAFETY_ENDPOINT and AZURE_CONTENT_SAFETY_KEY must be set together',
);

export const moderationConfigValues = {
  mode,
  openai: {
    apiKey: openaiApiKey,
    model: str('OPENAI_MODERATION_MODEL', {
      default: 'omni-moderation-latest',
    }),
  },
  azure: {
    endpoint: azureEndpoint,
    key: azureKey,
  },
  /**
   * How long a check made before publishing may take, across every provider
   * it tries. Past this the content is published and re-checked from the
   * queue, so a slow provider never holds a user's post.
   */
  inlineTimeoutMs: positiveOr(
    int('CONTENT_MODERATION_INLINE_TIMEOUT_MS'),
    1500,
  ),
  /** Per-request deadline for a queued (background) check. */
  backgroundTimeoutMs: positiveOr(
    int('CONTENT_MODERATION_BACKGROUND_TIMEOUT_MS'),
    10_000,
  ),
};

export type ModerationConfig = typeof moderationConfigValues;
