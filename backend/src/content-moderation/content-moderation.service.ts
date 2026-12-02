import { InjectQueue } from '@nestjs/bullmq';
import { Injectable, Logger } from '@nestjs/common';
import {
  ConfessionStatus,
  ModerationAutoAction,
  ModerationDecision,
  ModerationFlagStatus,
  ModerationSource,
  ModerationTargetType,
  Prisma,
} from '@prisma/client';
import type { Queue } from 'bullmq';
import { config } from '../config';
import type { ModerationMode } from '../config/moderation.config';
import { errorMessage } from '../common/utils/error.util';
import { PrismaService } from '../prisma/prisma.service';
import { StorageService } from '../uploads/uploads.service';
import { PRIVATE_PREFIXES } from '../uploads/private-prefixes';
import {
  CHECK_ATTEMPTS,
  CHECK_BACKOFF_MS,
  CONTENT_MODERATION_QUEUE,
  EXCERPT_MAX_CHARS,
  IMAGE_URL_TTL_SECONDS,
  JOB_CHECK_IMAGE,
  JOB_CHECK_TEXT,
} from './content-moderation.constants';
import { ContentBlockedException } from './content-blocked.exception';
import {
  BLOCK_SEXUAL_MINORS_AT,
  decide,
  type ContentKind,
  type PolicyAction,
  type PolicyDecision,
} from './content-moderation.policy';
import { AzureContentSafetyProvider } from './providers/azure-content-safety.provider';
import { OpenAiModerationProvider } from './providers/openai.provider';
import {
  ProviderInputError,
  ProviderUnavailableError,
  type ModerationProvider,
  type ProviderVerdict,
} from './providers/provider.types';
import {
  ModerationActionsService,
  STORAGE_KEY_SHAPE,
  stripMediaPrefix,
} from './moderation-actions.service';
import { classifyWithRules } from './rules/hinglish-rules';

/** The result of one check, before anything is written. */
export interface ModerationCheck {
  decision: PolicyDecision;
  /**
   * What the caller should actually do: the policy's action in `enforce`
   * mode; in `shadow` mode never more than FLAG; ALLOW when `off`.
   */
  effectiveAction: PolicyAction;
  verdicts: ProviderVerdict[];
  /**
   * False when a remote provider was configured but none answered: the rules
   * alone decided, and the caller should queue a re-check.
   */
  complete: boolean;
  /**
   * Whether trying again could help: some provider failed in a way that
   * passes (timeout, HTTP 5xx, network). False when every provider rejected
   * the input itself (an unsupported or oversized image), which no retry
   * changes.
   */
  retryable: boolean;
  /** Short reasons, e.g. "OPENAI: HTTP 503". For logs and the flag's details. */
  failures: string[];
  mode: ModerationMode;
}

/** Where a finding belongs, and who wrote it. */
export interface FlagTarget {
  targetType: ModerationTargetType;
  /** Null when the content was blocked before it was written. */
  targetId: string | null;
  field: string;
  authorId: string | null;
  mediaId?: string | null;
}

export interface TextJobData extends FlagTarget {
  text: string;
}

/**
 * An image to check, named by its Media id or by its storage key (profile,
 * community and event images are stored as keys). At least one is set.
 */
export interface ImageJobData extends FlagTarget {
  objectKey?: string | null;
}

/** What a feature service hands over before writing user content. */
export type ScreenTarget = Omit<FlagTarget, 'targetId' | 'mediaId'>;

/**
 * The outcome of `screen`, carried across the write and handed to `settle`
 * once the content has an id.
 */
export interface Screening {
  target: ScreenTarget;
  text: string;
  /** Null when nothing was checked inline (off, shadow, or no text). */
  check: ModerationCheck | null;
  /** Write the content hidden (confessions, `enforce` mode only). */
  hide: boolean;
  /** Self-harm was flagged: the author should be offered support. */
  selfHarm: boolean;
}

/**
 * Of the submitted fields, only those whose text differs from what is stored:
 * edit forms resend every field, and checking an unchanged one again would
 * re-open a flag a moderator already dismissed. Different surrounding
 * whitespace alone is not a change.
 */
export function changedFields<K extends string>(
  submitted: Partial<Record<K, string | null | undefined>>,
  before: Partial<Record<NoInfer<K>, string | null>> | null,
): Partial<Record<K, string | null | undefined>> {
  const out: Partial<Record<K, string | null | undefined>> = {};
  for (const key of Object.keys(submitted) as K[]) {
    const next = submitted[key];
    if (next === undefined) continue;
    if ((next ?? '').trim() !== (before?.[key] ?? '').trim()) out[key] = next;
  }
  return out;
}

/**
 * Several text fields screened as one check ("name" and "description" of a
 * community): their values joined, and the field names joined with "+" so a
 * reviewer and a removal know which fields it covers. Null when every value
 * is empty.
 */
export function joinFields(
  fields: Record<string, string | null | undefined>,
): { field: string; text: string } | null {
  const present = Object.entries(fields).filter(
    (entry): entry is [string, string] =>
      typeof entry[1] === 'string' && entry[1].trim() !== '',
  );
  if (present.length === 0) return null;
  return {
    field: present.map(([name]) => name).join('+'),
    text: present.map(([, value]) => value.trim()).join('\n'),
  };
}

/**
 * Classifies user content and records findings for people to review.
 *
 * Layers, in order: the in-house rules (always, no network), then OpenAI,
 * then Azure only if OpenAI could not answer. Nothing here removes, hides or
 * blocks anything: callers act on `effectiveAction`, and only the narrow
 * automatic actions the policy allows. Everything else is a person's call in
 * the admin portal.
 */
@Injectable()
export class ContentModerationService {
  private readonly logger = new Logger(ContentModerationService.name);
  private readonly providers: ModerationProvider[];

  constructor(
    private readonly prisma: PrismaService,
    private readonly storage: StorageService,
    openai: OpenAiModerationProvider,
    azure: AzureContentSafetyProvider,
    @InjectQueue(CONTENT_MODERATION_QUEUE) private readonly queue: Queue,
    private readonly actions: ModerationActionsService,
  ) {
    this.providers = [openai, azure];
  }

  get mode(): ModerationMode {
    return config.moderation.mode;
  }

  get enabled(): boolean {
    return this.mode !== 'off';
  }

  /**
   * Checks text before it is published. Bounded by the inline deadline; if no
   * provider answers in time the rules decide and `complete` is false.
   */
  checkText(
    targetType: ModerationTargetType,
    text: string,
    timeoutMs: number = config.moderation.inlineTimeoutMs,
  ): Promise<ModerationCheck> {
    return this.check(targetType, 'text', text, timeoutMs, (provider, signal) =>
      provider.classifyText(text, signal),
    );
  }

  /**
   * Screens text before it is written. Only `enforce` mode checks inline (and
   * may refuse the write); `shadow` adds no latency and checks after the write
   * from the queue. Throws ContentBlockedException for a BLOCK, after
   * recording it for review.
   */
  async screen(target: ScreenTarget, text: string): Promise<Screening> {
    const screening: Screening = {
      target,
      text,
      check: null,
      hide: false,
      selfHarm: false,
    };
    if (this.mode !== 'enforce' || !text.trim()) return screening;

    const check = await this.checkText(target.targetType, text);
    if (check.effectiveAction === 'BLOCK') {
      await this.recordFlag({ ...target, targetId: null }, check, {
        excerpt: text,
        autoAction: ModerationAutoAction.BLOCKED,
      }).catch((err: unknown) =>
        this.logger.error(`Could not record a block: ${errorMessage(err)}`),
      );
      throw new ContentBlockedException();
    }
    return {
      ...screening,
      check,
      hide: check.effectiveAction === 'HIDE',
      selfHarm: check.decision.selfHarm,
    };
  }

  /**
   * Finishes a screening once the content is written: records the finding
   * (if any) and queues whatever was not checked inline. Never throws; the
   * content is already saved and a missed check must not fail the request.
   */
  async settle(screening: Screening, targetId: string): Promise<void> {
    if (!this.enabled || !screening.text.trim()) return;
    const target: FlagTarget = { ...screening.target, targetId };
    try {
      if (screening.check) {
        await this.recordFlag(target, screening.check, {
          excerpt: screening.text,
          autoAction: screening.hide
            ? ModerationAutoAction.HIDDEN
            : ModerationAutoAction.NONE,
        });
      }
      if (!screening.check || !screening.check.complete) {
        await this.enqueueText({ ...target, text: screening.text });
      }
    } catch (err: unknown) {
      this.logger.error(
        `Could not settle a ${target.targetType} screening: ${errorMessage(err)}`,
      );
    }
  }

  /**
   * Queues a check of an image a user just attached: a Media id, or a stored
   * reference (`/api/media/<key>` or the bare key). Platform presets (full
   * URLs), CSS covers and empty values are skipped. Never throws.
   */
  async screenImage(
    target: FlagTarget & { targetId: string },
    ref: { mediaId?: string | null; objectKey?: string | null },
  ): Promise<void> {
    const stripped = ref.objectKey ? stripMediaPrefix(ref.objectKey) : null;
    // A storage key only: not a preset's full URL, a data URI, or a cover
    // that is a CSS gradient rather than an image.
    const objectKey =
      stripped && STORAGE_KEY_SHAPE.test(stripped) ? stripped : null;
    if (!ref.mediaId && !objectKey) return;
    await this.enqueueImage({
      ...target,
      mediaId: ref.mediaId ?? null,
      objectKey,
    });
  }

  /** Queues a check of text that was published without a complete one. */
  async enqueueText(data: TextJobData): Promise<void> {
    if (!this.enabled || !data.text.trim()) return;
    await this.enqueue(JOB_CHECK_TEXT, data, data);
  }

  /** Queues a check of an uploaded image. */
  async enqueueImage(data: ImageJobData): Promise<void> {
    if (!this.enabled || !this.anyProviderConfigured()) return;
    await this.enqueue(JOB_CHECK_IMAGE, data, data);
  }

  /**
   * Runs a queued text check. Throws while the providers are down so BullMQ
   * retries; on the last attempt records what the rules found instead.
   */
  async processTextJob(
    data: TextJobData,
    finalAttempt: boolean,
  ): Promise<void> {
    const result = await this.checkText(
      data.targetType,
      data.text,
      config.moderation.backgroundTimeoutMs,
    );
    if (!result.complete && result.retryable && !finalAttempt) {
      throw new Error(`Text check incomplete: ${result.failures.join('; ')}`);
    }
    const autoAction = await this.applyAutomaticAction(data, result);
    await this.recordFlag(data, result, { excerpt: data.text, autoAction });
  }

  /** Runs a queued image check. Same retry rule as text. */
  async processImageJob(
    data: ImageJobData,
    finalAttempt: boolean,
  ): Promise<void> {
    const media = data.mediaId
      ? await this.prisma.media.findUnique({
          where: { id: data.mediaId },
          select: { id: true, objectKey: true, mimeType: true, ownerId: true },
        })
      : data.objectKey
        ? await this.prisma.media.findUnique({
            where: { objectKey: data.objectKey },
            select: {
              id: true,
              objectKey: true,
              mimeType: true,
              ownerId: true,
            },
          })
        : null;
    if (!media) return; // Deleted before it was checked: nothing to review.
    // Platform defaults belong to no one and were chosen by Meetifyy.
    if (!media.ownerId) return;
    if (!isModeratableKey(media.objectKey)) {
      // Identity documents, DMs and support files never leave our storage.
      this.logger.warn(
        `Refused to send a private object to moderation (${data.targetType} ${data.field})`,
      );
      return;
    }
    const image = await this.checkableImage(media.objectKey, media.mimeType);
    if (!image) return;
    const signed = await this.storage.getSignedUrls(
      [image.key],
      IMAGE_URL_TTL_SECONDS,
    );
    const url = signed[image.key];
    if (!url) throw new Error('Could not sign the image URL');

    const result = await this.check(
      data.targetType,
      'image',
      '',
      config.moderation.backgroundTimeoutMs,
      (provider, signal) =>
        provider.classifyImage({ url, mimeType: image.mimeType }, signal),
    );
    if (!result.complete && result.retryable && !finalAttempt) {
      throw new Error(`Image check incomplete: ${result.failures.join('; ')}`);
    }
    if (!result.complete) {
      this.logger.warn(
        `Image ${media.id} was never checked: ${result.failures.join('; ')}`,
      );
      return;
    }
    const target = { ...data, mediaId: media.id };
    const autoAction = await this.applyAutomaticAction(target, result);
    await this.recordFlag(target, result, { autoAction });
  }

  /**
   * What to send for one stored object: an image itself, or for a video the
   * poster frame its uploader stored beside it (`<name>_thumb.webp`). Frames
   * from inside a video are not checked yet; that needs ffmpeg in the image.
   * Null when there is nothing checkable.
   */
  private async checkableImage(
    objectKey: string,
    mimeType: string,
  ): Promise<{ key: string; mimeType: string } | null> {
    if (mimeType.startsWith('image/')) return { key: objectKey, mimeType };
    if (!mimeType.startsWith('video/')) return null;
    const poster = videoPosterKey(objectKey);
    if (!poster || !(await this.storage.exists(poster))) return null;
    return { key: poster, mimeType: 'image/webp' };
  }

  /**
   * The automatic actions a queued check may take, in `enforce` mode only:
   * hide a confession, or take down content the policy blocks (sexual
   * content involving minors; explicit images). Returns what was done, for
   * the flag. A failure is logged and recorded as no action: the flag still
   * reaches a person.
   *
   * A person's call wins: once a moderator has restored or dismissed
   * something about this content, a later check never acts on it again by
   * itself (it still opens a flag for them).
   */
  private async applyAutomaticAction(
    target: FlagTarget,
    check: ModerationCheck,
  ): Promise<ModerationAutoAction> {
    const { targetId } = target;
    if (!targetId) return ModerationAutoAction.NONE;
    if (check.effectiveAction !== 'HIDE' && check.effectiveAction !== 'BLOCK') {
      return ModerationAutoAction.NONE;
    }
    try {
      const overruled = await this.prisma.moderationFlag.count({
        where: {
          targetType: target.targetType,
          targetId,
          decision: {
            in: [ModerationDecision.RESTORED, ModerationDecision.DISMISSED],
          },
        },
      });
      if (overruled > 0) return ModerationAutoAction.NONE;
      if (
        check.effectiveAction === 'HIDE' &&
        target.targetType === ModerationTargetType.CONFESSION
      ) {
        // Only VISIBLE goes to HIDDEN: never over a moderator's REMOVED.
        const hidden = await this.prisma.confession.updateMany({
          where: { id: targetId, status: ConfessionStatus.VISIBLE },
          data: { status: ConfessionStatus.HIDDEN },
        });
        return hidden.count > 0
          ? ModerationAutoAction.HIDDEN
          : ModerationAutoAction.NONE;
      }
      if (check.effectiveAction === 'BLOCK') {
        // BLOCKED is what restore() accepts as proof that moderation took it
        // down, so it is recorded only when this removal changed something:
        // content its author already deleted must stay deleted.
        const removed = await this.actions.remove(
          {
            targetType: target.targetType,
            targetId,
            field: target.field,
            authorId: target.authorId,
          },
          {
            notify: true,
            // Material involving minors is not kept anywhere.
            purgeMedia:
              check.decision.scores.SEXUAL_MINORS >= BLOCK_SEXUAL_MINORS_AT,
          },
        );
        return removed
          ? ModerationAutoAction.BLOCKED
          : ModerationAutoAction.NONE;
      }
    } catch (err: unknown) {
      this.logger.error(
        `Automatic ${check.effectiveAction} on ${target.targetType} failed: ${errorMessage(err)}`,
      );
    }
    return ModerationAutoAction.NONE;
  }

  /**
   * Writes the finding for a person to review, if there is one. An OPEN flag
   * already on the same target, field and image is updated rather than
   * duplicated, so an edit or a retry does not add a second queue entry.
   *
   * Returns the flag's id, or null when there was nothing to flag.
   */
  async recordFlag(
    target: FlagTarget,
    check: ModerationCheck,
    options: { excerpt?: string; autoAction?: ModerationAutoAction },
  ): Promise<string | null> {
    const { decision } = check;
    if (
      decision.action === 'ALLOW' ||
      !decision.severity ||
      !decision.topCategory
    ) {
      return null;
    }
    const lead = leadVerdict(check.verdicts, decision.topCategory);
    const data = {
      source: lead?.source ?? ModerationSource.RULES,
      model: lead?.model ?? null,
      scores: decision.scores as unknown as Prisma.InputJsonValue,
      details: {
        policyAction: decision.action,
        effectiveAction: check.effectiveAction,
        mode: check.mode,
        flagged: decision.flagged,
        selfHarm: decision.selfHarm,
        complete: check.complete,
        failures: check.failures,
        sources: check.verdicts.map((v) => ({
          source: v.source,
          model: v.model,
        })),
        evidence: check.verdicts.flatMap((v) => v.evidence),
      } satisfies Prisma.InputJsonValue,
      topCategory: decision.topCategory,
      severity: decision.severity,
      excerpt:
        options.excerpt === undefined ? null : toExcerpt(options.excerpt),
    };

    const existing = target.targetId
      ? await this.prisma.moderationFlag.findFirst({
          where: {
            targetType: target.targetType,
            targetId: target.targetId,
            field: target.field,
            mediaId: target.mediaId ?? null,
            status: ModerationFlagStatus.OPEN,
          },
          select: { id: true },
        })
      : null;

    if (existing) {
      await this.prisma.moderationFlag.update({
        where: { id: existing.id },
        // A re-check does not undo what an earlier one did: an automatic
        // action is only ever replaced by another one.
        data: {
          ...data,
          ...(options.autoAction &&
          options.autoAction !== ModerationAutoAction.NONE
            ? { autoAction: options.autoAction }
            : {}),
        },
      });
      return existing.id;
    }
    const created = await this.prisma.moderationFlag.create({
      data: {
        ...data,
        autoAction: options.autoAction ?? ModerationAutoAction.NONE,
        targetType: target.targetType,
        targetId: target.targetId,
        field: target.field,
        mediaId: target.mediaId ?? null,
        authorId: target.authorId,
      },
      select: { id: true },
    });
    this.logger.log(
      `Flagged ${target.targetType} ${target.field}: ${decision.topCategory} (${decision.severity}, ${check.mode})`,
    );
    return created.id;
  }

  // ── internals ──────────────────────────────────────────────────────────

  private anyProviderConfigured(): boolean {
    return this.providers.some((p) => p.isConfigured());
  }

  private async check(
    targetType: ModerationTargetType,
    kind: ContentKind,
    text: string,
    timeoutMs: number,
    call: (
      p: ModerationProvider,
      signal: AbortSignal,
    ) => Promise<ProviderVerdict>,
  ): Promise<ModerationCheck> {
    const mode = this.mode;
    if (mode === 'off') {
      return {
        decision: decide(targetType, kind, []),
        effectiveAction: 'ALLOW',
        verdicts: [],
        complete: true,
        retryable: false,
        failures: [],
        mode,
      };
    }

    const verdicts: ProviderVerdict[] = [];
    if (kind === 'text' && text.trim()) verdicts.push(classifyWithRules(text));

    const remote = await this.classifyRemote(call, timeoutMs);
    if (remote.verdict) verdicts.push(remote.verdict);

    const decision = decide(targetType, kind, verdicts);
    return {
      decision,
      effectiveAction: effectiveActionFor(mode, decision.action),
      verdicts,
      complete: remote.verdict !== null || !this.anyProviderConfigured(),
      retryable: remote.verdict === null && remote.transient,
      failures: remote.failures,
      mode,
    };
  }

  /**
   * Asks each configured provider in turn until one answers. The deadline is
   * shared, but the first provider gets only two thirds of it when there is a
   * fallback, so a hung primary still leaves the fallback time to answer.
   */
  private async classifyRemote(
    call: (
      p: ModerationProvider,
      signal: AbortSignal,
    ) => Promise<ProviderVerdict>,
    timeoutMs: number,
  ): Promise<{
    verdict: ProviderVerdict | null;
    failures: string[];
    /** At least one failure could pass on a later attempt. */
    transient: boolean;
  }> {
    const configured = this.providers.filter((p) => p.isConfigured());
    const failures: string[] = [];
    let transient = false;
    const overall = AbortSignal.timeout(timeoutMs);
    const startedAt = Date.now();

    for (const [index, provider] of configured.entries()) {
      const remaining = timeoutMs - (Date.now() - startedAt);
      if (remaining <= 0 || overall.aborted) {
        failures.push(`${provider.source}: no time left`);
        transient = true;
        continue;
      }
      const isLast = index === configured.length - 1;
      const budget = isLast ? remaining : Math.ceil(remaining * (2 / 3));
      const signal = AbortSignal.any([overall, AbortSignal.timeout(budget)]);
      try {
        return { verdict: await call(provider, signal), failures, transient };
      } catch (err: unknown) {
        if (err instanceof ProviderInputError) {
          failures.push(err.message);
        } else if (err instanceof ProviderUnavailableError) {
          failures.push(err.message);
          transient = true;
        } else {
          failures.push(`${provider.source}: ${errorMessage(err)}`);
          transient = true;
        }
      }
    }
    if (failures.length > 0) {
      this.logger.warn(
        `Moderation providers did not answer: ${failures.join('; ')}`,
      );
    }
    return { verdict: null, failures, transient };
  }

  private async enqueue(
    name: string,
    data: TextJobData | ImageJobData,
    target: FlagTarget,
  ): Promise<void> {
    const imageId =
      target.mediaId ?? ('objectKey' in data ? data.objectKey : null) ?? null;
    try {
      await this.queue.add(name, data, {
        // An image is checked once: its bytes never change. Text jobs carry
        // their own snapshot and are not de-duplicated, so an edit made while
        // an earlier check is still queued is checked too; recordFlag folds
        // both into one open flag.
        ...(name === JOB_CHECK_IMAGE && imageId
          ? { jobId: `${name}-${imageId}` }
          : {}),
        attempts: CHECK_ATTEMPTS,
        backoff: { type: 'exponential', delay: CHECK_BACKOFF_MS },
        removeOnComplete: true,
        // Redis never evicts: failures are kept for a week, at most 1,000.
        removeOnFail: { age: 7 * 24 * 3600, count: 1000 },
      });
    } catch (err: unknown) {
      // A check that cannot be queued is a missed check, not a failed
      // request: the user's content is already saved.
      this.logger.error(
        `Could not queue a ${name} for ${target.targetType}: ${errorMessage(err)}`,
      );
    }
  }
}

/**
 * Where a video's poster frame is stored: `posts/abc.mp4` →
 * `posts/abc_thumb.webp`. Mirrors MediaCleanupService.variantKeysFor and the
 * client's deriveThumbnailKey.
 */
export function videoPosterKey(objectKey: string): string | null {
  const match = objectKey.match(
    /^([a-z0-9_-]+)\/([A-Za-z0-9._-]+)\.(mp4|webm|ogv|mov)$/i,
  );
  return match ? `${match[1]}/${match[2]}_thumb.webp` : null;
}

export function effectiveActionFor(
  mode: ModerationMode,
  action: PolicyAction,
): PolicyAction {
  if (mode === 'off') return 'ALLOW';
  if (mode === 'shadow') return action === 'ALLOW' ? 'ALLOW' : 'FLAG';
  return action;
}

/** Never send identity documents, DMs, voice notes or support files out. */
export function isModeratableKey(key: string): boolean {
  return !PRIVATE_PREFIXES.some((prefix) => key.startsWith(prefix));
}

/** The verdict that gave the top category its score (a remote one on a tie). */
function leadVerdict(
  verdicts: readonly ProviderVerdict[],
  category: keyof ProviderVerdict['scores'],
): ProviderVerdict | undefined {
  let lead: ProviderVerdict | undefined;
  for (const verdict of verdicts) {
    if (
      !lead ||
      verdict.scores[category] > lead.scores[category] ||
      (verdict.scores[category] === lead.scores[category] &&
        lead.source === ModerationSource.RULES)
    ) {
      lead = verdict;
    }
  }
  return lead;
}

function toExcerpt(text: string): string {
  const chars = Array.from(text.trim());
  return chars.length <= EXCERPT_MAX_CHARS
    ? chars.join('')
    : `${chars.slice(0, EXCERPT_MAX_CHARS - 1).join('')}…`;
}
