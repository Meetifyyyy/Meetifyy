import type { ModerationSource } from '@prisma/client';
import { errorMessage } from '../../common/utils/error.util';
import { ProviderInputError, ProviderUnavailableError } from './provider.types';

/**
 * POSTs JSON and returns the parsed body as `unknown` for the caller to
 * narrow. Every failure becomes one of the two provider errors:
 *
 *   400 / 413 / 415 / 422   ProviderInputError: this input will never pass
 *   anything else           ProviderUnavailableError: try the next provider
 *
 * The response body of a failed call is not included in the error: it can
 * echo the submitted content back, and errors end up in logs and Sentry.
 */
export async function postJson(
  source: ModerationSource,
  url: string,
  headers: Record<string, string>,
  body: unknown,
  signal: AbortSignal,
): Promise<unknown> {
  let response: Response;
  try {
    response = await fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...headers },
      body: JSON.stringify(body),
      signal,
    });
  } catch (err: unknown) {
    throw new ProviderUnavailableError(source, errorMessage(err));
  }
  if (!response.ok) {
    // Drain the body so the connection can be reused; its content is dropped.
    await response.text().catch(() => '');
    const reason = `HTTP ${response.status}`;
    if ([400, 413, 415, 422].includes(response.status)) {
      throw new ProviderInputError(source, reason);
    }
    throw new ProviderUnavailableError(source, reason);
  }
  try {
    return (await response.json()) as unknown;
  } catch (err: unknown) {
    throw new ProviderUnavailableError(
      source,
      `unreadable response: ${errorMessage(err)}`,
    );
  }
}
