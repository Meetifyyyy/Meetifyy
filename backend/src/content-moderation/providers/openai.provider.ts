import { Injectable } from '@nestjs/common';
import { ModerationSource } from '@prisma/client';
import { config } from '../../config';
import {
  clampScore,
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

export const OPENAI_MODERATION_URL = 'https://api.openai.com/v1/moderations';

/** Image types the moderation endpoint accepts. */
const OPENAI_IMAGE_TYPES = new Set([
  'image/png',
  'image/jpeg',
  'image/webp',
  'image/gif',
]);

/**
 * OpenAI's moderation endpoint (`omni-moderation-latest`). Free to call.
 * Text and images; for images only the sexual, violence and self-harm
 * categories are scored, the rest come back as 0.
 */
@Injectable()
export class OpenAiModerationProvider implements ModerationProvider {
  readonly source = ModerationSource.OPENAI;

  isConfigured(): boolean {
    return Boolean(config.moderation.openai.apiKey);
  }

  classifyText(text: string, signal: AbortSignal): Promise<ProviderVerdict> {
    return this.moderate(text, signal);
  }

  classifyImage(
    image: ImageInput,
    signal: AbortSignal,
  ): Promise<ProviderVerdict> {
    if (!OPENAI_IMAGE_TYPES.has(image.mimeType)) {
      return Promise.reject(
        new ProviderInputError(
          this.source,
          `image type ${image.mimeType} not supported`,
        ),
      );
    }
    return this.moderate(
      [{ type: 'image_url', image_url: { url: image.url } }],
      signal,
    );
  }

  private async moderate(
    input: unknown,
    signal: AbortSignal,
  ): Promise<ProviderVerdict> {
    const body = await postJson(
      this.source,
      OPENAI_MODERATION_URL,
      { Authorization: `Bearer ${config.moderation.openai.apiKey}` },
      { model: config.moderation.openai.model, input },
      signal,
    );
    return parseOpenAiResponse(body);
  }
}

/**
 * Narrows the endpoint's response and maps its categories onto ours. The
 * "/threatening" and "/graphic" sub-categories fold into their parents, and a
 * threat also counts as violence.
 */
export function parseOpenAiResponse(body: unknown): ProviderVerdict {
  const root = asRecord(body);
  const results = root?.results;
  const first = Array.isArray(results) ? asRecord(results[0]) : null;
  const raw = asRecord(first?.category_scores);
  if (!root || !raw) {
    throw new ProviderUnavailableError(
      ModerationSource.OPENAI,
      'response had no category_scores',
    );
  }
  const s = (key: string) => clampScore(raw[key]);
  const scores: CategoryScores = {
    ...emptyScores(),
    SEXUAL: s('sexual'),
    SEXUAL_MINORS: s('sexual/minors'),
    HARASSMENT: Math.max(s('harassment'), s('harassment/threatening')),
    HATE: Math.max(s('hate'), s('hate/threatening')),
    VIOLENCE: Math.max(
      s('violence'),
      s('violence/graphic'),
      s('harassment/threatening'),
      s('hate/threatening'),
    ),
    SELF_HARM: Math.max(
      s('self-harm'),
      s('self-harm/intent'),
      s('self-harm/instructions'),
    ),
    ILLICIT: Math.max(s('illicit'), s('illicit/violent')),
  };
  const model =
    typeof root.model === 'string' && root.model
      ? root.model
      : config.moderation.openai.model;
  return {
    source: ModerationSource.OPENAI,
    model,
    scores,
    evidence: [],
  };
}
