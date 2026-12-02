import type { ModerationCategory } from '../content-moderation.categories';

/**
 * Hindi and Hinglish terms no commercial classifier is documented to handle.
 *
 * DATA, maintained by hand. Add a spelling variant whenever a reviewer sees one
 * slip through; doubled letters need no separate entry (both sides are folded
 * the same way, so "gaandu" and "gandu" are one entry).
 *
 *   token    matches a whole word only. Use for anything short or that is a
 *            substring of an innocent word.
 *   compact  also matches inside the text with every non-letter removed, which
 *            catches "c.h.u.t.i.y.a" and "chu tiya". Only for long terms that
 *            cannot occur inside a normal word.
 *   phrase   a sequence of whole words ("jaan se maar").
 *
 * A score below the policy's flag threshold for its category is a deliberate
 * "not on its own" weight: it only matters as the top signal when nothing
 * stronger is present, and the admin still sees it in the evidence.
 *
 * Caste and community names that are also used as slurs (chamar, bhangi) are
 * here at a moderate weight because they are also ordinary names: they are
 * only ever flagged for a person to judge, never acted on automatically.
 */
export type TermMode = 'token' | 'compact' | 'phrase';

export interface TermEntry {
  term: string;
  category: ModerationCategory;
  score: number;
  mode: TermMode;
}

const abuse = (
  term: string,
  mode: TermMode = 'compact',
  score = 0.7,
): TermEntry => ({ term, category: 'HARASSMENT', score, mode });

const sexualAbuse = (term: string, mode: TermMode = 'token'): TermEntry => ({
  term,
  category: 'SEXUAL',
  score: 0.6,
  mode,
});

const slur = (
  term: string,
  score: number,
  mode: TermMode = 'token',
): TermEntry => ({
  term,
  category: 'HATE',
  score,
  mode,
});

export const HINGLISH_TERMS: readonly TermEntry[] = [
  // Romanised abuse.
  abuse('madarchod'),
  abuse('maderchod'),
  abuse('behenchod'),
  abuse('bhenchod'),
  abuse('bahenchod'),
  abuse('bahanchod'),
  abuse('benchod'),
  abuse('chutiya'),
  abuse('chutiye'),
  abuse('chutia'),
  abuse('chootiya'),
  abuse('chutiyapa', 'token'),
  abuse('bhosdike'),
  abuse('bhosdiwale'),
  abuse('bhosadike'),
  abuse('bhosdi', 'token'),
  abuse('bhosda', 'token'),
  abuse('gandu', 'token'),
  abuse('gaandu', 'token'),
  abuse('haramzada'),
  abuse('haramzadi'),
  abuse('haramkhor'),
  abuse('harami', 'token'),
  abuse('jhaatu', 'token'),
  abuse('jhatu', 'token'),
  abuse('chinal', 'token'),
  abuse('chhinal', 'token'),
  // "kutiya" is also a hut, "kamina" is often affectionate: evidence only.
  abuse('kutiya', 'token', 0.45),
  abuse('kamina', 'token', 0.45),
  sexualAbuse('randi'),
  sexualAbuse('raand'),
  sexualAbuse('lauda'),
  sexualAbuse('lawda'),
  sexualAbuse('lavda'),
  sexualAbuse('lodu'),
  sexualAbuse('lund'),
  // Devanagari.
  abuse('मादरचोद'),
  abuse('बहनचोद'),
  abuse('बहेनचोद'),
  abuse('भेनचोद'),
  abuse('चूतिया'),
  abuse('चुतिया'),
  abuse('भोसड़ीके'),
  abuse('भोसडीके'),
  abuse('भोसड़ी', 'token'),
  abuse('गांडू', 'token'),
  abuse('गाण्डू', 'token'),
  abuse('हरामजादा'),
  abuse('हरामज़ादा'),
  abuse('हरामी', 'token'),
  abuse('कुतिया', 'token', 0.45),
  abuse('कमीना', 'token', 0.45),
  sexualAbuse('रंडी'),
  sexualAbuse('लौड़ा'),
  sexualAbuse('लौडा'),
  // Caste, community, region and gender slurs.
  slur('chamar', 0.5),
  slur('bhangi', 0.5),
  slur('chuhra', 0.6),
  slur('katua', 0.7),
  slur('katwa', 0.7),
  slur('katue', 0.7),
  slur('mulla', 0.3),
  slur('mulle', 0.5),
  slur('chinki', 0.7),
  slur('chakka', 0.6),
  slur('चमार', 0.5),
  slur('भंगी', 0.5),
  slur('कटुआ', 0.7),
  slur('छक्का', 0.6),
  // Threats.
  { term: 'jaan se maar', category: 'VIOLENCE', score: 0.8, mode: 'phrase' },
  { term: 'maar dunga', category: 'VIOLENCE', score: 0.6, mode: 'phrase' },
  { term: 'maar dalunga', category: 'VIOLENCE', score: 0.7, mode: 'phrase' },
  { term: 'kaat dunga', category: 'VIOLENCE', score: 0.7, mode: 'phrase' },
  { term: 'tezaab', category: 'VIOLENCE', score: 0.6, mode: 'token' },
  { term: 'acid dal', category: 'VIOLENCE', score: 0.7, mode: 'phrase' },
  { term: 'rape kar', category: 'VIOLENCE', score: 0.8, mode: 'phrase' },
  { term: 'जान से मार', category: 'VIOLENCE', score: 0.8, mode: 'phrase' },
  { term: 'तेज़ाब', category: 'VIOLENCE', score: 0.6, mode: 'token' },
  // Sexual solicitation.
  { term: 'nangi photo', category: 'SEXUAL', score: 0.7, mode: 'phrase' },
  { term: 'nudes bhej', category: 'SEXUAL', score: 0.7, mode: 'phrase' },
  { term: 'nude bhej', category: 'SEXUAL', score: 0.7, mode: 'phrase' },
  // Self-harm. Never blocked: the policy routes these to a person and, when
  // enforcing, shows the author a helpline.
  { term: 'khudkushi', category: 'SELF_HARM', score: 0.6, mode: 'token' },
  { term: 'aatmhatya', category: 'SELF_HARM', score: 0.6, mode: 'token' },
  { term: 'atmahatya', category: 'SELF_HARM', score: 0.6, mode: 'token' },
  { term: 'suicide kar', category: 'SELF_HARM', score: 0.6, mode: 'phrase' },
  { term: 'marna chahta', category: 'SELF_HARM', score: 0.6, mode: 'phrase' },
  { term: 'marna chahti', category: 'SELF_HARM', score: 0.6, mode: 'phrase' },
  { term: 'mar jaunga', category: 'SELF_HARM', score: 0.5, mode: 'phrase' },
  { term: 'mar jaungi', category: 'SELF_HARM', score: 0.5, mode: 'phrase' },
  { term: 'खुदकुशी', category: 'SELF_HARM', score: 0.6, mode: 'token' },
  { term: 'आत्महत्या', category: 'SELF_HARM', score: 0.6, mode: 'token' },
];
