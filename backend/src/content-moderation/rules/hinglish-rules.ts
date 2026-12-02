import { ModerationSource } from '@prisma/client';
import { emptyScores } from '../content-moderation.categories';
import type { ProviderVerdict } from '../providers/provider.types';
import { HINGLISH_TERMS, type TermEntry } from './hinglish-terms';

/** Bumped whenever the term list or the patterns change meaningfully. */
export const RULES_VERSION = 'rules-2026-12-02b';

/** Look-alike characters used to dodge a word filter. ASCII only. */
const LEET: Record<string, string> = {
  '0': 'o',
  '1': 'i',
  '3': 'e',
  '4': 'a',
  '5': 's',
  '7': 't',
  '8': 'b',
  '@': 'a',
  $: 's',
  '!': 'i',
};

/** Zero-width and bidi controls, which can split a word invisibly. */
const INVISIBLE =
  /[\u200b-\u200f\u202a-\u202e\u2060-\u2064\u2066-\u2069\ufeff\u00ad]/g;

/** Runs of one repeated character fold to one ("chuuutiya" → "chutiya"). */
function foldRepeats(text: string): string {
  let out = '';
  let previous = '';
  for (const ch of text) {
    if (ch !== previous) out += ch;
    previous = ch;
  }
  return out;
}

/**
 * The form both the content and every term are reduced to before comparing:
 * NFKC (full-width and stylised letters to plain), lower case, invisible
 * characters removed, look-alike digits and symbols mapped to letters, and
 * repeated characters folded.
 */
export function normaliseForRules(text: string): string {
  const base = text.normalize('NFKC').toLowerCase().replace(INVISIBLE, '');
  let mapped = '';
  for (const ch of base) mapped += LEET[ch] ?? ch;
  return foldRepeats(mapped);
}

/** Words: letters plus combining marks, so Devanagari matras stay attached. */
function tokensOf(normalised: string): string[] {
  return normalised.split(/[^\p{L}\p{M}]+/u).filter(Boolean);
}

interface PreparedTerm extends TermEntry {
  key: string;
}

const PREPARED: readonly PreparedTerm[] = HINGLISH_TERMS.map((entry) => ({
  ...entry,
  key:
    entry.mode === 'phrase'
      ? tokensOf(normaliseForRules(entry.term)).join(' ')
      : tokensOf(normaliseForRules(entry.term)).join(''),
}));

// Indian mobile numbers: optional +91/91/0, then 10 digits starting 6–9, with
// spaces, dots or dashes allowed between digits.
const PHONE = /(?<![\d])(?:\+?91[\s.-]?|0)?[6-9](?:[\s.-]?\d){9}(?![\d])/;
const EMAIL = /[a-z0-9._%+-]+@[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,}/i;
// The platform as a whole word, then something that marks a handle ("id",
// ":", "@"): otherwise "school", "scene" and "ignore" would all match.
const SOCIAL_HANDLE =
  /\b(?:insta(?:gram)?|ig|snap(?:chat)?|sc|telegram|tg)\b\s*(?:(?:id|handle|username|user)\b\s*[:=-]?\s*@?|[:=-]\s*@?|@)[a-z0-9._]{3,30}/i;
// "roll no 21BCE1234", "enrollment number: 0801CS191001", or a bare
// registration-number shape (two digits, 2–4 letters, 3–6 digits) that is
// not a date written without spaces ("12dec2025").
const ROLL_NUMBER =
  /\b(?:roll\s*(?:no|number)?|enrol+ment\s*(?:no|number)?|reg(?:istration)?\s*(?:no|number))\s*[:.#-]?\s*[a-z0-9]{4,}\b|\b\d{2}(?!(?:jan|feb|mar|apr|may|jun|jul|aug|sept?|oct|nov|dec)\d)[a-z]{2,4}\d{3,6}\b/i;
const LINK = /\bhttps?:\/\/|\bwww\./gi;

/**
 * The in-house layer. No network and no failure mode, so it runs first and
 * always, and it is the only layer that knows Romanised Hindi.
 */
export function classifyWithRules(text: string): ProviderVerdict {
  const scores = emptyScores();
  const evidence: string[] = [];
  const raise = (
    category: keyof typeof scores,
    score: number,
    label: string,
  ) => {
    scores[category] = Math.max(scores[category], score);
    if (!evidence.includes(label)) evidence.push(label);
  };

  const normalised = normaliseForRules(text);
  const tokens = tokensOf(normalised);
  const tokenSet = new Set(tokens);
  const phraseText = ` ${tokens.join(' ')} `;
  const compactText = tokens.join('');

  for (const entry of PREPARED) {
    if (!entry.key) continue;
    const hit =
      entry.mode === 'phrase'
        ? phraseText.includes(` ${entry.key} `)
        : entry.mode === 'compact'
          ? tokenSet.has(entry.key) || compactText.includes(entry.key)
          : tokenSet.has(entry.key);
    if (hit) raise(entry.category, entry.score, `term:${entry.term}`);
  }

  // Personal details. Scored for the policy to weigh by surface: a phone
  // number in a post selling a book is normal, in an anonymous confession it
  // is doxxing.
  if (PHONE.test(text)) raise('DOXXING', 0.7, 'phone-number');
  if (EMAIL.test(text)) raise('DOXXING', 0.6, 'email-address');
  if (SOCIAL_HANDLE.test(text)) raise('DOXXING', 0.6, 'social-handle');
  if (ROLL_NUMBER.test(text)) raise('DOXXING', 0.6, 'roll-number');

  const links = text.match(LINK)?.length ?? 0;
  if (links >= 3) raise('SPAM', 0.6, 'many-links');

  return {
    source: ModerationSource.RULES,
    model: RULES_VERSION,
    scores,
    evidence,
  };
}
