import type { ModerationSource } from '@prisma/client';
import type { CategoryScores } from '../content-moderation.categories';

/** One source's opinion of one piece of content. */
export interface ProviderVerdict {
  source: ModerationSource;
  /** The provider's model id, or a version label for the in-house rules. */
  model: string;
  scores: CategoryScores;
  /** Short labels saying what matched (rules only); never the content. */
  evidence: string[];
}

/** An image the provider may fetch or be sent. */
export interface ImageInput {
  /** A short-lived signed URL. */
  url: string;
  mimeType: string;
}

/** A remote classifier. The in-house rules are not one: they cannot fail. */
export interface ModerationProvider {
  readonly source: ModerationSource;
  /** False when this environment has no credentials for it. */
  isConfigured(): boolean;
  classifyText(text: string, signal: AbortSignal): Promise<ProviderVerdict>;
  classifyImage(
    image: ImageInput,
    signal: AbortSignal,
  ): Promise<ProviderVerdict>;
}

/**
 * The provider could not give an answer: network failure, timeout, an error
 * status, or a response that did not have the expected shape. The caller
 * falls back to the next provider; it is never shown to a user.
 */
export class ProviderUnavailableError extends Error {
  constructor(
    readonly source: ModerationSource,
    reason: string,
  ) {
    super(`${source} moderation unavailable: ${reason}`);
    this.name = 'ProviderUnavailableError';
  }
}

/**
 * This input cannot be classified by this provider at all (too large, an
 * unsupported image type). Trying again will not help; the next provider may.
 */
export class ProviderInputError extends Error {
  constructor(
    readonly source: ModerationSource,
    reason: string,
  ) {
    super(`${source} cannot classify this input: ${reason}`);
    this.name = 'ProviderInputError';
  }
}

/** A plain-object view of an unknown value, or null. */
export function asRecord(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : null;
}
