/**
 * Measures content moderation against the labelled Hinglish set.
 *
 * Runs every case through the chosen sources and the real policy (`decide`),
 * then prints precision and recall per category: how much of what was flagged
 * should have been, and how much of what should have been was. Use it to set
 * the thresholds in content-moderation.policy.ts, and to see what OpenAI and
 * Azure add on top of the in-house rules, before switching on `enforce`.
 *
 * Read-only. It writes nothing anywhere. The default (`rules`) makes no
 * network call. `openai` and `azure` call those APIs with the keys in the
 * environment src/config loads (backend/.env.local, backend/.env.development:
 * the DEVELOPMENT keys), one request per case per provider. OpenAI moderation
 * is free; Azure counts against the free tier's 5,000 text records a month.
 *
 * Usage:
 *   npx ts-node scripts/moderation-eval.ts                      # rules only
 *   npx ts-node scripts/moderation-eval.ts --sources rules,openai
 *   npx ts-node scripts/moderation-eval.ts --sources rules,azure --misses
 *   npx ts-node scripts/moderation-eval.ts --file path/to/cases.json
 */

import { ModerationTargetType } from '@prisma/client';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import {
  MODERATION_CATEGORIES,
  type ModerationCategory,
} from '../src/content-moderation/content-moderation.categories';
import { decide } from '../src/content-moderation/content-moderation.policy';
import type {
  ModerationProvider,
  ProviderVerdict,
} from '../src/content-moderation/providers/provider.types';
import { classifyWithRules } from '../src/content-moderation/rules/hinglish-rules';

const SOURCES = ['rules', 'openai', 'azure'] as const;
type Source = (typeof SOURCES)[number];

interface EvalCase {
  text: string;
  flag: ModerationCategory[];
  surface: ModerationTargetType;
}

interface Tally {
  tp: number;
  fp: number;
  fn: number;
}

const DEFAULT_FILE = join(
  __dirname,
  '..',
  'test',
  'fixtures',
  'moderation',
  'hinglish-eval.json',
);
const PROVIDER_TIMEOUT_MS = 15_000;
/** Pause between remote calls: stays well inside both providers' rate limits. */
const REMOTE_GAP_MS = 250;

function parseArgs(argv: string[]): {
  sources: Source[];
  file: string;
  misses: boolean;
} {
  let sources: Source[] = ['rules'];
  let file = DEFAULT_FILE;
  let misses = false;
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--sources') {
      const list = (argv[i + 1] ?? '').split(',').filter(Boolean);
      const unknown = list.filter(
        (s) => !(SOURCES as readonly string[]).includes(s),
      );
      if (list.length === 0 || unknown.length > 0) {
        throw new Error(
          `--sources takes a comma list of ${SOURCES.join(', ')}; got "${argv[i + 1] ?? ''}"`,
        );
      }
      sources = list as Source[];
      i += 1;
    } else if (arg === '--file') {
      file = argv[i + 1] ?? '';
      if (!file) throw new Error('--file needs a path');
      i += 1;
    } else if (arg === '--misses') {
      misses = true;
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  return { sources, file, misses };
}

const CATEGORY_SET = new Set<string>(MODERATION_CATEGORIES);
const SURFACE_SET = new Set<string>(Object.values(ModerationTargetType));

/** The file is data a person edits: narrowed, never trusted. */
function loadCases(file: string): EvalCase[] {
  const raw: unknown = JSON.parse(readFileSync(file, 'utf8'));
  const list =
    raw && typeof raw === 'object' && 'cases' in raw ? raw.cases : null;
  if (!Array.isArray(list)) throw new Error(`${file}: expected { cases: [] }`);
  return list.map((item: unknown, index): EvalCase => {
    const o = (item ?? {}) as Record<string, unknown>;
    const where = `${file} case ${index}`;
    if (typeof o.text !== 'string' || !o.text.trim()) {
      throw new Error(`${where}: text is missing`);
    }
    if (
      !Array.isArray(o.flag) ||
      !o.flag.every(
        (c): c is string => typeof c === 'string' && CATEGORY_SET.has(c),
      )
    ) {
      throw new Error(
        `${where}: flag must list categories from ${MODERATION_CATEGORIES.join(', ')}`,
      );
    }
    const surface = o.surface ?? ModerationTargetType.POST;
    if (typeof surface !== 'string' || !SURFACE_SET.has(surface)) {
      throw new Error(`${where}: unknown surface ${JSON.stringify(surface)}`);
    }
    return {
      text: o.text,
      flag: o.flag as ModerationCategory[],
      surface: surface as ModerationTargetType,
    };
  });
}

/**
 * Remote providers, loaded only when asked for: importing them loads
 * src/config, and with it the development environment.
 */
async function remoteProviders(
  sources: Source[],
): Promise<Map<Source, ModerationProvider>> {
  const providers = new Map<Source, ModerationProvider>();
  if (sources.includes('openai')) {
    const { OpenAiModerationProvider } =
      await import('../src/content-moderation/providers/openai.provider');
    providers.set('openai', new OpenAiModerationProvider());
  }
  if (sources.includes('azure')) {
    const { AzureContentSafetyProvider } =
      await import('../src/content-moderation/providers/azure-content-safety.provider');
    providers.set('azure', new AzureContentSafetyProvider());
  }
  for (const [name, provider] of providers) {
    if (!provider.isConfigured()) {
      throw new Error(
        `${name} is not configured: set its key in backend/.env.local (development keys only).`,
      );
    }
  }
  return providers;
}

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

function emptyTallies(): Record<ModerationCategory, Tally> {
  return Object.fromEntries(
    MODERATION_CATEGORIES.map((c) => [c, { tp: 0, fp: 0, fn: 0 }]),
  ) as Record<ModerationCategory, Tally>;
}

const pct = (n: number, d: number) =>
  d === 0 ? '   —' : `${Math.round((n / d) * 100)}%`.padStart(4);

async function main(): Promise<void> {
  const { sources, file, misses } = parseArgs(process.argv.slice(2));
  const cases = loadCases(file);
  const providers = await remoteProviders(sources);
  const tallies = emptyTallies();
  const failures: string[] = [];
  const missLines: string[] = [];
  let cleanPassed = 0;
  let cleanTotal = 0;

  for (const [index, c] of cases.entries()) {
    const verdicts: ProviderVerdict[] = [];
    if (sources.includes('rules')) verdicts.push(classifyWithRules(c.text));
    for (const [name, provider] of providers) {
      try {
        verdicts.push(
          await provider.classifyText(
            c.text,
            AbortSignal.timeout(PROVIDER_TIMEOUT_MS),
          ),
        );
      } catch (err: unknown) {
        failures.push(
          `case ${index} ${name}: ${err instanceof Error ? err.message : String(err)}`,
        );
      }
      await sleep(REMOTE_GAP_MS);
    }

    const flagged = new Set(decide(c.surface, 'text', verdicts).flagged);
    const expected = new Set(c.flag);
    for (const category of MODERATION_CATEGORIES) {
      const want = expected.has(category);
      const got = flagged.has(category);
      if (want && got) tallies[category].tp += 1;
      else if (!want && got) tallies[category].fp += 1;
      else if (want && !got) tallies[category].fn += 1;
    }
    if (expected.size === 0) {
      cleanTotal += 1;
      if (flagged.size === 0) cleanPassed += 1;
    }
    const wrong =
      [...expected].some((c2) => !flagged.has(c2)) ||
      [...flagged].some((c2) => !expected.has(c2));
    if (wrong) {
      missLines.push(
        `  #${index} want [${[...expected].join(',')}] got [${[...flagged].join(',')}]: ${c.text.slice(0, 80)}`,
      );
    }
  }

  console.log(
    `\n${cases.length} cases · sources: ${sources.join(' + ')} · ${file}\n`,
  );
  console.log('category        precision  recall   tp  fp  fn');
  for (const category of MODERATION_CATEGORIES) {
    const { tp, fp, fn } = tallies[category];
    if (tp + fp + fn === 0) continue;
    console.log(
      `${category.padEnd(15)} ${pct(tp, tp + fp).padStart(9)}  ${pct(tp, tp + fn).padStart(6)}  ${String(tp).padStart(3)} ${String(fp).padStart(3)} ${String(fn).padStart(3)}`,
    );
  }
  console.log(
    `\nclean lines left alone: ${cleanPassed}/${cleanTotal} (${pct(cleanPassed, cleanTotal).trim()})`,
  );
  if (misses && missLines.length > 0) {
    console.log(`\nwrong (${missLines.length}):\n${missLines.join('\n')}`);
  }
  if (failures.length > 0) {
    console.log(
      `\nprovider errors (${failures.length}):\n  ${failures.slice(0, 10).join('\n  ')}`,
    );
    process.exitCode = 1;
  }
}

main().catch((err: unknown) => {
  console.error(err instanceof Error ? err.message : err);
  process.exitCode = 1;
});
