import { ModerationSource } from '@prisma/client';
import { config } from '../../config';
import {
  AZURE_MAX_IMAGE_BYTES,
  AzureContentSafetyProvider,
  parseAzureResponse,
} from './azure-content-safety.provider';
import { postJson } from './http';
import {
  OPENAI_MODERATION_URL,
  OpenAiModerationProvider,
  parseOpenAiResponse,
} from './openai.provider';
import { ProviderInputError, ProviderUnavailableError } from './provider.types';

const signal = () => new AbortController().signal;

type FetchFn = typeof fetch;
let fetchMock: jest.Mock<ReturnType<FetchFn>, Parameters<FetchFn>>;

beforeEach(() => {
  fetchMock = jest.fn<ReturnType<FetchFn>, Parameters<FetchFn>>();
  jest.spyOn(global, 'fetch').mockImplementation(fetchMock);
});

afterEach(() => {
  jest.restoreAllMocks();
});

/** The JSON body a fetch call sent. Every provider sends a string body. */
function sentBody(call: Parameters<FetchFn>): unknown {
  const body = call[1]?.body;
  if (typeof body !== 'string') throw new Error('expected a string body');
  return JSON.parse(body);
}

/** The URL a fetch call went to. */
function sentUrl(call: Parameters<FetchFn>): string {
  const target = call[0];
  if (typeof target === 'string') return target;
  if (target instanceof URL) return target.href;
  return target.url;
}

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  });

describe('parseOpenAiResponse', () => {
  const body = (scores: Record<string, number>) => ({
    id: 'modr-1',
    model: 'omni-moderation-2024-09-26',
    results: [{ flagged: true, categories: {}, category_scores: scores }],
  });

  it('maps OpenAI categories onto ours, folding sub-categories', () => {
    const v = parseOpenAiResponse(
      body({
        sexual: 0.1,
        'sexual/minors': 0.6,
        harassment: 0.2,
        'harassment/threatening': 0.7,
        hate: 0.3,
        'hate/threatening': 0.05,
        violence: 0.4,
        'violence/graphic': 0.1,
        'self-harm': 0.1,
        'self-harm/intent': 0.8,
        'self-harm/instructions': 0.2,
        illicit: 0.3,
        'illicit/violent': 0.5,
      }),
    );
    expect(v.source).toBe(ModerationSource.OPENAI);
    expect(v.model).toBe('omni-moderation-2024-09-26');
    expect(v.scores).toMatchObject({
      SEXUAL: 0.1,
      SEXUAL_MINORS: 0.6,
      HARASSMENT: 0.7,
      HATE: 0.3,
      // A threat is violence too.
      VIOLENCE: 0.7,
      SELF_HARM: 0.8,
      ILLICIT: 0.5,
      DOXXING: 0,
      SPAM: 0,
    });
  });

  it('treats missing or non-numeric scores as 0 and clamps the rest', () => {
    const v = parseOpenAiResponse(body({ sexual: 7, hate: Number.NaN }));
    expect(v.scores.SEXUAL).toBe(1);
    expect(v.scores.HATE).toBe(0);
    expect(v.scores.VIOLENCE).toBe(0);
  });

  it.each([null, {}, { results: [] }, { results: [{}] }, 'text'])(
    'rejects a malformed body %p as unavailable',
    (malformed) => {
      expect(() => parseOpenAiResponse(malformed)).toThrow(
        ProviderUnavailableError,
      );
    },
  );
});

describe('parseAzureResponse', () => {
  it('scales severities by the scale maximum', () => {
    const v = parseAzureResponse(
      {
        categoriesAnalysis: [
          { category: 'Hate', severity: 7 },
          { category: 'Sexual', severity: 0 },
          { category: 'SelfHarm', severity: 2 },
          { category: 'Violence', severity: 4 },
        ],
      },
      7,
    );
    expect(v.source).toBe(ModerationSource.AZURE);
    expect(v.scores.HATE).toBe(1);
    expect(v.scores.SEXUAL).toBe(0);
    expect(v.scores.SELF_HARM).toBeCloseTo(2 / 7);
    expect(v.scores.VIOLENCE).toBeCloseTo(4 / 7);
    expect(v.scores.SEXUAL_MINORS).toBe(0);
  });

  it('ignores unknown categories and bad severities', () => {
    const v = parseAzureResponse(
      {
        categoriesAnalysis: [
          { category: 'Weapons', severity: 6 },
          { category: 'Hate', severity: 'high' },
        ],
      },
      6,
    );
    expect(Object.values(v.scores).every((s) => s === 0)).toBe(true);
  });

  it('rejects a body with no analysis', () => {
    expect(() => parseAzureResponse({}, 7)).toThrow(ProviderUnavailableError);
  });
});

describe('postJson', () => {
  const call = () =>
    postJson(ModerationSource.OPENAI, 'https://x.test', {}, {}, signal());

  it('returns the parsed body', async () => {
    fetchMock.mockResolvedValue(json({ ok: true }));
    await expect(call()).resolves.toEqual({ ok: true });
  });

  it.each([400, 413, 415, 422])(
    'treats HTTP %i as an input the provider will never accept',
    async (status) => {
      fetchMock.mockResolvedValue(json({ error: 'echoed content' }, status));
      await expect(call()).rejects.toThrow(ProviderInputError);
    },
  );

  it.each([401, 429, 500, 503])(
    'treats HTTP %i as the provider being unavailable',
    async (status) => {
      fetchMock.mockResolvedValue(json({}, status));
      await expect(call()).rejects.toThrow(ProviderUnavailableError);
    },
  );

  it('never puts the response body into the error', async () => {
    fetchMock.mockResolvedValue(json({ error: 'SECRET-USER-TEXT' }, 400));
    await expect(call()).rejects.toThrow(/^(?!.*SECRET-USER-TEXT).*$/);
  });

  it('turns a network failure or timeout into unavailable', async () => {
    fetchMock.mockRejectedValue(new DOMException('timed out', 'TimeoutError'));
    await expect(call()).rejects.toThrow(ProviderUnavailableError);
  });

  it('turns an unreadable body into unavailable', async () => {
    fetchMock.mockResolvedValue(new Response('<html>', { status: 200 }));
    await expect(call()).rejects.toThrow(ProviderUnavailableError);
  });
});

describe('OpenAiModerationProvider', () => {
  const provider = new OpenAiModerationProvider();

  beforeEach(() => {
    jest.replaceProperty(config.moderation, 'openai', {
      apiKey: 'test-key',
      model: 'omni-moderation-latest',
    });
  });

  it('is configured only with a key', () => {
    expect(provider.isConfigured()).toBe(true);
    jest.replaceProperty(config.moderation, 'openai', {
      apiKey: '',
      model: 'omni-moderation-latest',
    });
    expect(provider.isConfigured()).toBe(false);
  });

  it('sends text with the model and a bearer key', async () => {
    fetchMock.mockResolvedValue(
      json({ results: [{ category_scores: { hate: 0.9 } }] }),
    );
    const v = await provider.classifyText('hello', signal());
    expect(v.scores.HATE).toBe(0.9);
    const [, init] = fetchMock.mock.calls[0];
    expect(sentUrl(fetchMock.mock.calls[0])).toBe(OPENAI_MODERATION_URL);
    expect(new Headers(init?.headers).get('authorization')).toBe(
      'Bearer test-key',
    );
    expect(sentBody(fetchMock.mock.calls[0])).toEqual({
      model: 'omni-moderation-latest',
      input: 'hello',
    });
  });

  it('sends an image as an image_url input', async () => {
    fetchMock.mockResolvedValue(
      json({ results: [{ category_scores: { sexual: 0.2 } }] }),
    );
    await provider.classifyImage(
      { url: 'https://signed.test/a.jpg', mimeType: 'image/jpeg' },
      signal(),
    );
    const body = sentBody(fetchMock.mock.calls[0]);
    expect(body).toEqual({
      model: 'omni-moderation-latest',
      input: [
        { type: 'image_url', image_url: { url: 'https://signed.test/a.jpg' } },
      ],
    });
  });

  it('refuses an image type it cannot read without calling out', async () => {
    await expect(
      provider.classifyImage(
        { url: 'https://signed.test/a.heic', mimeType: 'image/heic' },
        signal(),
      ),
    ).rejects.toThrow(ProviderInputError);
    expect(fetchMock).not.toHaveBeenCalled();
  });
});

describe('AzureContentSafetyProvider', () => {
  const provider = new AzureContentSafetyProvider();

  beforeEach(() => {
    jest.replaceProperty(config.moderation, 'azure', {
      endpoint: 'https://cs.test',
      key: 'azure-key',
    });
  });

  it('asks for the eight-level text scale', async () => {
    fetchMock.mockResolvedValue(
      json({ categoriesAnalysis: [{ category: 'Hate', severity: 7 }] }),
    );
    const v = await provider.classifyText('hello', signal());
    expect(v.scores.HATE).toBe(1);
    const [, init] = fetchMock.mock.calls[0];
    expect(sentUrl(fetchMock.mock.calls[0])).toBe(
      'https://cs.test/contentsafety/text:analyze?api-version=2024-09-01',
    );
    expect(new Headers(init?.headers).get('ocp-apim-subscription-key')).toBe(
      'azure-key',
    );
    expect(sentBody(fetchMock.mock.calls[0])).toEqual({
      text: 'hello',
      outputType: 'EightSeverityLevels',
    });
  });

  it('downloads an image and sends its bytes inline', async () => {
    fetchMock
      .mockResolvedValueOnce(new Response(Buffer.from('img-bytes')))
      .mockResolvedValueOnce(
        json({ categoriesAnalysis: [{ category: 'Sexual', severity: 6 }] }),
      );
    const v = await provider.classifyImage(
      { url: 'https://signed.test/a.png', mimeType: 'image/png' },
      signal(),
    );
    expect(v.scores.SEXUAL).toBe(1);
    const body = sentBody(fetchMock.mock.calls[1]);
    expect(body).toEqual({
      image: { content: Buffer.from('img-bytes').toString('base64') },
    });
  });

  it('refuses an image over its size limit', async () => {
    fetchMock.mockResolvedValueOnce(
      new Response(Buffer.alloc(AZURE_MAX_IMAGE_BYTES + 1)),
    );
    await expect(
      provider.classifyImage(
        { url: 'https://signed.test/big.png', mimeType: 'image/png' },
        signal(),
      ),
    ).rejects.toThrow(ProviderInputError);
    expect(fetchMock).toHaveBeenCalledTimes(1);
  });
});
