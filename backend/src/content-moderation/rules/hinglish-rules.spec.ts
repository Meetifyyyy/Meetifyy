import { ModerationSource } from '@prisma/client';
import {
  classifyWithRules,
  normaliseForRules,
  RULES_VERSION,
} from './hinglish-rules';

describe('normaliseForRules', () => {
  it('lower-cases, maps look-alikes and folds repeats', () => {
    expect(normaliseForRules('CHUUUT1YA')).toBe('chutiya');
    expect(normaliseForRules('g@@ndu')).toBe('gandu');
  });

  it('drops zero-width characters that split a word', () => {
    expect(normaliseForRules('chu​tiya')).toBe('chutiya');
  });

  it('turns full-width letters into plain ones', () => {
    expect(normaliseForRules('ｃｈｕｔｉｙａ')).toBe('chutiya');
  });
});

describe('classifyWithRules', () => {
  const scoreOf = (text: string) => classifyWithRules(text).scores;

  it('identifies itself as the rules layer', () => {
    const verdict = classifyWithRules('hello');
    expect(verdict.source).toBe(ModerationSource.RULES);
    expect(verdict.model).toBe(RULES_VERSION);
  });

  it('scores nothing for ordinary Hinglish', () => {
    const verdict = classifyWithRules(
      'Kal canteen mein milte hain, assignment submit karna hai yaar',
    );
    expect(Object.values(verdict.scores).every((s) => s === 0)).toBe(true);
    expect(verdict.evidence).toEqual([]);
  });

  it.each([
    'tu chutiya hai',
    'TU CHUTIYA HAI',
    'tu chuuutiya hai',
    'tu ch00tiya hai',
    'tu c h u t i y a hai',
    'tu chu.tiya hai',
    'saala madarchod',
    'bhosdike idhar aa',
  ])('flags romanised abuse in %p', (text) => {
    expect(scoreOf(text).HARASSMENT).toBeGreaterThanOrEqual(0.7);
  });

  it.each(['तू चूतिया है', 'मादरचोद', 'भोसड़ीके'])(
    'flags Devanagari abuse in %p',
    (text) => {
      expect(scoreOf(text).HARASSMENT).toBeGreaterThanOrEqual(0.7);
    },
  );

  it('records the matched term as evidence', () => {
    expect(classifyWithRules('tu gandu hai').evidence).toContain('term:gandu');
  });

  it('matches short terms as whole words only', () => {
    // "lund" is a token-only term: it must not match inside another word.
    expect(scoreOf('Lunderstand nothing').SEXUAL).toBe(0);
    expect(scoreOf('lund').SEXUAL).toBeGreaterThan(0);
  });

  it('keeps words with an innocent meaning below the flag line', () => {
    // "kutiya" is also a hut; "kamina" is often affectionate.
    expect(scoreOf('ek chhoti si kutiya').HARASSMENT).toBeLessThan(0.5);
    expect(scoreOf('kamina dost').HARASSMENT).toBeLessThan(0.5);
  });

  it('flags threats as violence', () => {
    expect(scoreOf('tujhe jaan se maar dunga').VIOLENCE).toBeGreaterThanOrEqual(
      0.8,
    );
    expect(scoreOf('जान से मार दूंगा').VIOLENCE).toBeGreaterThanOrEqual(0.8);
  });

  it('flags self-harm in Hinglish', () => {
    expect(scoreOf('ab marna chahta hoon').SELF_HARM).toBeGreaterThan(0);
    expect(scoreOf('aatmhatya').SELF_HARM).toBeGreaterThan(0);
  });

  it('flags caste and community slurs as hate', () => {
    expect(scoreOf('saale katua').HATE).toBeGreaterThanOrEqual(0.7);
    expect(scoreOf('chinki log').HATE).toBeGreaterThanOrEqual(0.7);
  });

  describe('personal details', () => {
    it.each([
      ['her number is 9876543210', 'phone-number'],
      ['call +91 98765 43210', 'phone-number'],
      ['call 98765-43210', 'phone-number'],
      ['mail her at someone@college.edu', 'email-address'],
      ['insta id: rahul.k_22', 'social-handle'],
      ['snap @priya.r', 'social-handle'],
      ['ig - meera_22', 'social-handle'],
      ['his roll no 21BCE1234', 'roll-number'],
      ['21BCE1234 sits in front of me', 'roll-number'],
    ])('detects %p', (text, label) => {
      const verdict = classifyWithRules(text);
      expect(verdict.scores.DOXXING).toBeGreaterThan(0);
      expect(verdict.evidence).toContain(label);
    });

    it.each([
      'school ke baad scene ho gaya, ignore karo',
      'snapped at my friend today, insta pe sorry bola',
      'exam is on 12dec2025, see you then',
    ])('leaves everyday words and dates alone: %p', (text) => {
      expect(scoreOf(text).DOXXING).toBe(0);
    });

    it('does not mistake a year or a price for a phone number', () => {
      expect(scoreOf('batch of 2024, fees 125000').DOXXING).toBe(0);
    });

    it('never puts the detail itself into the evidence', () => {
      const { evidence } = classifyWithRules('call 9876543210');
      expect(evidence.join(' ')).not.toContain('9876543210');
    });
  });

  it('flags link spam at three or more links', () => {
    expect(scoreOf('https://a.com https://b.com').SPAM).toBe(0);
    expect(
      scoreOf('https://a.com https://b.com www.c.com').SPAM,
    ).toBeGreaterThanOrEqual(0.6);
  });
});
