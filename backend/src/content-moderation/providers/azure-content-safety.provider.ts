import { Injectable } from '@nestjs/common';
import { ModerationSource } from '@prisma/client';
import { config } from '../../config';
import { errorMessage } from '../../common/utils/error.util';
import {
  emptyScores,
  type CategoryScores,
} from '../content-moderation.categories';
import { postJson } from './http';
import {
  asRecord,
  ProviderInputError,
  ProviderUnavailableError,
  type ImageInput,
  type ModerationProvider,
  type ProviderVerdict,
} from './provider.types';

export const AZURE_API_VERSION = '2024-09-01';
/** The image endpoint refuses anything larger. */
export const AZURE_MAX_IMAGE_BYTES = 4 * 1024 * 1024;
/** The text endpoint's limit, in characters. */
export const AZURE_MAX_TEXT_CHARS = 10_000;

const AZURE_IMAGE_TYPES = new Set([
  'image/jpeg',
  'image/png',
  'image/gif',
  'image/bmp',
  'image/tiff',
  'image/webp',
]);

/**
 * Azure AI Content Safety, the fallback when OpenAI cannot answer. Its free
 * tier stops (rather than bills) at 5,000 texts and 5,000 images a month, so
 * it is only ever asked when the primary failed.
 *
 * Four categories (Hate, SelfHarm, Sexual, Violence). Text is asked for the
 * eight-level scale (0–7) and images come back on the four-level one
 * (0, 2, 4, 6); both are divided by their maximum to give 0–1. Azure has no
 * separate minors category, so SEXUAL_MINORS is always 0 from here.
 */
@Injectable()
export class AzureContentSafetyProvider implements ModerationProvider {
  readonly source = ModerationSource.AZURE;

  isConfigured(): boolean {
    return Boolean(
      config.moderation.azure.endpoint && config.moderation.azure.key,
    );
  }

  async classifyText(
    text: string,
    signal: AbortSignal,
  ): Promise<ProviderVerdict> {
    const body = await postJson(
      this.source,
      this.url('text:analyze'),
      this.headers(),
      {
        text: Array.from(text).slice(0, AZURE_MAX_TEXT_CHARS).join(''),
        outputType: 'EightSeverityLevels',
      },
      signal,
    );
    return parseAzureResponse(body, 7);
  }

  async classifyImage(
    image: ImageInput,
    signal: AbortSignal,
  ): Promise<ProviderVerdict> {
    if (!AZURE_IMAGE_TYPES.has(image.mimeType)) {
      throw new ProviderInputError(
        this.source,
        `image type ${image.mimeType} not supported`,
      );
    }
    // Azure takes an Azure blob URL or the bytes; an R2 signed URL is neither,
    // so the image is downloaded here and sent inline.
    const bytes = await downloadImage(image.url, signal);
    const body = await postJson(
      this.source,
      this.url('image:analyze'),
      this.headers(),
      { image: { content: bytes.toString('base64') } },
      signal,
    );
    return parseAzureResponse(body, 6);
  }

  private url(operation: string): string {
    return `${config.moderation.azure.endpoint}/contentsafety/${operation}?api-version=${AZURE_API_VERSION}`;
  }

  private headers(): Record<string, string> {
    return { 'Ocp-Apim-Subscription-Key': config.moderation.azure.key };
  }
}

async function downloadImage(
  url: string,
  signal: AbortSignal,
): Promise<Buffer> {
  let response: Response;
  try {
    response = await fetch(url, { signal });
  } catch (err: unknown) {
    throw new ProviderUnavailableError(
      ModerationSource.AZURE,
      `image download failed: ${errorMessage(err)}`,
    );
  }
  if (!response.ok) {
    await response.text().catch(() => '');
    throw new ProviderUnavailableError(
      ModerationSource.AZURE,
      `image download failed: HTTP ${response.status}`,
    );
  }
  const declared = Number(response.headers.get('content-length'));
  if (Number.isFinite(declared) && declared > AZURE_MAX_IMAGE_BYTES) {
    await response.body?.cancel().catch(() => undefined);
    throw new ProviderInputError(ModerationSource.AZURE, 'image over 4 MB');
  }
  const bytes = Buffer.from(await response.arrayBuffer());
  if (bytes.length > AZURE_MAX_IMAGE_BYTES) {
    throw new ProviderInputError(ModerationSource.AZURE, 'image over 4 MB');
  }
  return bytes;
}

const AZURE_CATEGORY_MAP: Record<string, keyof CategoryScores> = {
  Hate: 'HATE',
  SelfHarm: 'SELF_HARM',
  Sexual: 'SEXUAL',
  Violence: 'VIOLENCE',
};

/** Narrows `categoriesAnalysis` and scales each severity by `maxSeverity`. */
export function parseAzureResponse(
  body: unknown,
  maxSeverity: number,
): ProviderVerdict {
  const analysis = asRecord(body)?.categoriesAnalysis;
  if (!Array.isArray(analysis)) {
    throw new ProviderUnavailableError(
      ModerationSource.AZURE,
      'response had no categoriesAnalysis',
    );
  }
  const scores = emptyScores();
  for (const entry of analysis) {
    const item = asRecord(entry);
    const category =
      typeof item?.category === 'string' &&
      Object.hasOwn(AZURE_CATEGORY_MAP, item.category)
        ? AZURE_CATEGORY_MAP[item.category]
        : undefined;
    const severity = item?.severity;
    if (
      !category ||
      typeof severity !== 'number' ||
      !Number.isFinite(severity)
    ) {
      continue;
    }
    scores[category] = Math.min(1, Math.max(0, severity / maxSeverity));
  }
  return {
    source: ModerationSource.AZURE,
    model: `content-safety-${AZURE_API_VERSION}`,
    scores,
    evidence: [],
  };
}
