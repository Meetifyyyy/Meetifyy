import {
  ModerationSource,
  ModerationTargetType,
  ReportPriority,
} from '@prisma/client';
import {
  emptyScores,
  type CategoryScores,
} from './content-moderation.categories';
import {
  BASE_THRESHOLDS,
  decide,
  thresholdsFor,
} from './content-moderation.policy';
import type { ProviderVerdict } from './providers/provider.types';

const verdict = (
  scores: Partial<CategoryScores>,
  source: ModerationSource = ModerationSource.OPENAI,
): ProviderVerdict => ({
  source,
  model: 'test',
  scores: { ...emptyScores(), ...scores },
  evidence: [],
});

const { POST, COMMENT, CONFESSION, PROFILE } = ModerationTargetType;

describe('decide', () => {
  it('allows clean content', () => {
    const d = decide(POST, 'text', [verdict({ HARASSMENT: 0.1 })]);
    expect(d).toMatchObject({
      action: 'ALLOW',
      severity: null,
      topCategory: null,
      flagged: [],
    });
  });

  it('allows when there are no verdicts at all', () => {
    expect(decide(POST, 'text', []).action).toBe('ALLOW');
  });

  it('flags at the threshold as MEDIUM', () => {
    const d = decide(COMMENT, 'text', [
      verdict({ HARASSMENT: BASE_THRESHOLDS.HARASSMENT.flag }),
    ]);
    expect(d.action).toBe('FLAG');
    expect(d.severity).toBe(ReportPriority.MEDIUM);
    expect(d.topCategory).toBe('HARASSMENT');
  });

  it('marks HIGH at the high threshold, but still only flags a post', () => {
    const d = decide(POST, 'text', [verdict({ VIOLENCE: 0.9 })]);
    expect(d.action).toBe('FLAG');
    expect(d.severity).toBe(ReportPriority.HIGH);
  });

  it('takes the highest score per category across sources', () => {
    const d = decide(POST, 'text', [
      verdict({ HATE: 0.1 }, ModerationSource.RULES),
      verdict({ HATE: 0.85 }),
    ]);
    expect(d.scores.HATE).toBe(0.85);
    expect(d.severity).toBe(ReportPriority.HIGH);
  });

  it('orders flagged categories by score', () => {
    const d = decide(POST, 'text', [
      verdict({ HARASSMENT: 0.6, HATE: 0.9, VIOLENCE: 0.55 }),
    ]);
    expect(d.flagged).toEqual(['HATE', 'HARASSMENT', 'VIOLENCE']);
    expect(d.topCategory).toBe('HATE');
  });

  describe('blocking', () => {
    it('blocks sexual content involving minors, text or image', () => {
      for (const kind of ['text', 'image'] as const) {
        const d = decide(POST, kind, [verdict({ SEXUAL_MINORS: 0.5 })]);
        expect(d.action).toBe('BLOCK');
        expect(d.severity).toBe(ReportPriority.CRITICAL);
      }
    });

    it('treats any minors signal under the block line as HIGH', () => {
      const d = decide(POST, 'text', [verdict({ SEXUAL_MINORS: 0.25 })]);
      expect(d.action).toBe('FLAG');
      expect(d.severity).toBe(ReportPriority.HIGH);
    });

    it('blocks explicit sexual images', () => {
      const d = decide(PROFILE, 'image', [verdict({ SEXUAL: 0.95 })]);
      expect(d.action).toBe('BLOCK');
    });

    it('never blocks sexual text, however high', () => {
      const d = decide(POST, 'text', [verdict({ SEXUAL: 0.99 })]);
      expect(d.action).toBe('FLAG');
      expect(d.severity).toBe(ReportPriority.HIGH);
    });
  });

  describe('self-harm', () => {
    it('is flagged for a person and marked for the helpline', () => {
      const d = decide(POST, 'text', [verdict({ SELF_HARM: 0.95 })]);
      expect(d.action).toBe('FLAG');
      expect(d.selfHarm).toBe(true);
      expect(d.severity).toBe(ReportPriority.HIGH);
    });

    it('never hides a confession about self-harm', () => {
      const d = decide(CONFESSION, 'text', [verdict({ SELF_HARM: 0.95 })]);
      expect(d.action).toBe('FLAG');
      expect(d.selfHarm).toBe(true);
    });
  });

  describe('confessions', () => {
    it('flags sooner than other surfaces', () => {
      const score = BASE_THRESHOLDS.HARASSMENT.flag * 0.85;
      expect(
        decide(POST, 'text', [verdict({ HARASSMENT: score })]).action,
      ).toBe('ALLOW');
      expect(
        decide(CONFESSION, 'text', [verdict({ HARASSMENT: score })]).action,
      ).toBe('FLAG');
    });

    it('hides only HIGH findings; ordinary swearing is reviewed', () => {
      expect(
        decide(CONFESSION, 'text', [verdict({ HARASSMENT: 0.7 })]).action,
      ).toBe('FLAG');
      expect(
        decide(CONFESSION, 'text', [verdict({ HARASSMENT: 0.9 })]).action,
      ).toBe('HIDE');
    });

    it('counts personal details, which other surfaces ignore', () => {
      expect(decide(POST, 'text', [verdict({ DOXXING: 0.7 })]).action).toBe(
        'ALLOW',
      );
      const d = decide(CONFESSION, 'text', [verdict({ DOXXING: 0.7 })]);
      expect(d.action).toBe('HIDE');
      expect(d.topCategory).toBe('DOXXING');
      expect(
        decide(CONFESSION, 'text', [verdict({ DOXXING: 0.6 })]).action,
      ).toBe('FLAG');
    });

    it('keeps categories that never trigger switched off', () => {
      expect(thresholdsFor(CONFESSION).SPAM.high).toBeGreaterThan(1);
    });
  });
});
