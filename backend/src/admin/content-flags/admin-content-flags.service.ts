import {
  BadRequestException,
  ConflictException,
  HttpException,
  Injectable,
  Logger,
  NotFoundException,
} from '@nestjs/common';
import {
  ModerationAutoAction,
  ModerationDecision,
  ModerationFlagStatus,
  ModerationSource,
  ModerationTargetType,
  Prisma,
  ReportPriority,
  ReportStatus,
  ReportTargetType,
} from '@prisma/client';
import { errorMessage } from '../../common/utils/error.util';
import {
  ModerationActionsService,
  stripMediaPrefix,
  AUDIT_REMOVED_KEY,
  type ActionTarget,
} from '../../content-moderation/moderation-actions.service';
import { PrismaService } from '../../prisma/prisma.service';
import { StorageService } from '../../uploads/uploads.service';
import { AdminUsersService } from '../users/admin-users.service';
import type {
  BulkContentFlagDto,
  ContentFlagDecisionDto,
  ReportContentAction,
} from './content-flags.dto';

export interface ContentFlagFilters {
  status?: string;
  severity?: string;
  targetType?: string;
  source?: string;
  category?: string;
  page?: number;
  limit?: number;
}

/** The author as a reviewer sees them. Never set for a confession. */
export interface FlagAuthor {
  id: string;
  username: string;
  displayName: string;
  avatar: string | null;
  accountStatus: string;
}

const FLAG_LIST_SELECT = {
  id: true,
  targetType: true,
  targetId: true,
  mediaId: true,
  field: true,
  authorId: true,
  source: true,
  model: true,
  scores: true,
  topCategory: true,
  severity: true,
  autoAction: true,
  excerpt: true,
  status: true,
  decision: true,
  decisionNote: true,
  reviewedAt: true,
  createdAt: true,
  updatedAt: true,
  reviewedBy: { select: { id: true, email: true } },
} satisfies Prisma.ModerationFlagSelect;

type FlagRow = Prisma.ModerationFlagGetPayload<{
  select: typeof FLAG_LIST_SELECT;
}>;

/** The flag's target, as user reports name the same thing. */
const REPORT_TARGET: Partial<Record<ModerationTargetType, ReportTargetType>> = {
  POST: ReportTargetType.POST,
  COMMENT: ReportTargetType.COMMENT,
  CONFESSION: ReportTargetType.CONFESSION,
  COMMUNITY: ReportTargetType.COMMUNITY,
  PROFILE: ReportTargetType.USER,
};

/** The other way round, for acting on a report's content. */
const MODERATION_TARGET: Partial<
  Record<ReportTargetType, ModerationTargetType>
> = {
  POST: ModerationTargetType.POST,
  COMMENT: ModerationTargetType.COMMENT,
  CONFESSION: ModerationTargetType.CONFESSION,
  COMMUNITY: ModerationTargetType.COMMUNITY,
  USER: ModerationTargetType.PROFILE,
};

const OPEN_REPORT_STATUSES = [ReportStatus.PENDING, ReportStatus.UNDER_REVIEW];

/** Images are signed for a few minutes: long enough to look, no longer. */
const REVIEW_URL_TTL_SECONDS = 300;

/** Who decided, from where: written on the audit row. */
export interface DecisionContext {
  adminId: string;
}

/**
 * The admin portal's side of content moderation: the queue of automated
 * findings, and the decisions people take on them.
 *
 * A decision acts (through ModerationActionsService), then closes the flag
 * together with every other open flag and open user report on the same
 * content, and writes an audit row, in one transaction. Acting first means a
 * failed removal leaves the flag open to try again, rather than closed over
 * content that is still up.
 *
 * A confession's author is never part of a response here. Warn and Suspend
 * reach them without showing who they are; seeing the author stays with the
 * audited reveal flow on reports.
 */
@Injectable()
export class AdminContentFlagsService {
  private readonly logger = new Logger(AdminContentFlagsService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly actions: ModerationActionsService,
    private readonly adminUsers: AdminUsersService,
    private readonly storage: StorageService,
  ) {}

  async list(filters: ContentFlagFilters) {
    const page = filters.page ?? 1;
    const limit = filters.limit ?? 20;
    const where: Prisma.ModerationFlagWhereInput = {};
    const status = enumValue(ModerationFlagStatus, filters.status, 'status');
    const severity = enumValue(ReportPriority, filters.severity, 'severity');
    const targetType = enumValue(
      ModerationTargetType,
      filters.targetType,
      'targetType',
    );
    const source = enumValue(ModerationSource, filters.source, 'source');
    if (status) where.status = status;
    if (severity) where.severity = severity;
    if (targetType) where.targetType = targetType;
    if (source) where.source = source;
    if (filters.category) {
      if (!/^[A-Z_]{1,40}$/.test(filters.category)) {
        throw new BadRequestException('Unknown category.');
      }
      where.topCategory = filters.category;
    }

    const [total, rows] = await Promise.all([
      this.prisma.moderationFlag.count({ where }),
      this.prisma.moderationFlag.findMany({
        where,
        select: FLAG_LIST_SELECT,
        // Worst first, then newest. Severity sorts in the enum's order.
        orderBy: [{ severity: 'desc' }, { createdAt: 'desc' }],
        skip: (page - 1) * limit,
        take: limit,
      }),
    ]);
    const authors = await this.authorsOf(rows);
    return {
      data: rows.map((row) => this.present(row, authors)),
      meta: { total, page, limit, totalPages: Math.ceil(total / limit) },
    };
  }

  async stats() {
    const [byStatus, openBySeverity, openByTarget, openByCategory] =
      await Promise.all([
        this.prisma.moderationFlag.groupBy({
          by: ['status'],
          _count: { _all: true },
        }),
        this.prisma.moderationFlag.groupBy({
          by: ['severity'],
          where: { status: ModerationFlagStatus.OPEN },
          _count: { _all: true },
        }),
        this.prisma.moderationFlag.groupBy({
          by: ['targetType'],
          where: { status: ModerationFlagStatus.OPEN },
          _count: { _all: true },
        }),
        this.prisma.moderationFlag.groupBy({
          by: ['topCategory'],
          where: { status: ModerationFlagStatus.OPEN },
          _count: { _all: true },
        }),
      ]);
    const tally = <K extends string>(
      rows: Array<Record<K, string> & { _count: { _all: number } }>,
      key: K,
    ): Record<string, number> =>
      Object.fromEntries(rows.map((r) => [r[key], r._count._all]));
    const statuses = tally(byStatus, 'status');
    return {
      open: statuses.OPEN ?? 0,
      byStatus: statuses,
      openBySeverity: tally(openBySeverity, 'severity'),
      openByTargetType: tally(openByTarget, 'targetType'),
      openByCategory: tally(openByCategory, 'topCategory'),
    };
  }

  /**
   * One flag with what a reviewer needs to decide: the content as it is now,
   * the flagged image, the author's record, and user reports on the same
   * content.
   */
  async detail(id: string) {
    const row = await this.prisma.moderationFlag.findUnique({
      where: { id },
      select: { ...FLAG_LIST_SELECT, details: true },
    });
    if (!row) throw new NotFoundException('Flag not found.');
    const authors = await this.authorsOf([row]);
    const isConfession = row.targetType === ModerationTargetType.CONFESSION;
    const reportType = REPORT_TARGET[row.targetType];

    const [target, image, history, reports, otherFlags] = await Promise.all([
      row.targetId ? this.preview(row.targetType, row.targetId) : null,
      this.flaggedImage(row),
      row.authorId && !isConfession ? this.authorHistory(row.authorId) : null,
      row.targetId && reportType
        ? this.prisma.report.findMany({
            where: { targetType: reportType, targetId: row.targetId },
            select: {
              id: true,
              reason: true,
              description: true,
              status: true,
              priority: true,
              createdAt: true,
            },
            orderBy: { createdAt: 'desc' },
            take: 20,
          })
        : [],
      row.targetId
        ? this.prisma.moderationFlag.count({
            where: {
              targetType: row.targetType,
              targetId: row.targetId,
              id: { not: row.id },
            },
          })
        : 0,
    ]);

    return {
      ...this.present(row, authors),
      details: row.details,
      target,
      image,
      authorHistory: history,
      reports,
      otherFlagsOnTarget: otherFlags,
    };
  }

  /**
   * Applies a reviewer's decision. An OPEN flag takes any decision; a closed
   * one can only be RESTORED, to undo a removal.
   */
  async decide(
    id: string,
    dto: ContentFlagDecisionDto,
    context: DecisionContext,
  ) {
    await this.applyDecision(id, dto, context);
    return this.detail(id);
  }

  private async applyDecision(
    id: string,
    dto: ContentFlagDecisionDto,
    context: DecisionContext,
  ): Promise<void> {
    const flag = await this.prisma.moderationFlag.findUnique({
      where: { id },
      select: {
        id: true,
        targetType: true,
        targetId: true,
        field: true,
        authorId: true,
        status: true,
        decision: true,
        autoAction: true,
      },
    });
    if (!flag) throw new NotFoundException('Flag not found.');
    const { decision } = dto;

    // A decided flag only takes a restore. Whether there is anything to
    // restore, and whether moderation (not the author) took it down, is
    // checked by restore() itself.
    if (
      flag.status !== ModerationFlagStatus.OPEN &&
      (decision !== ModerationDecision.RESTORED ||
        flag.decision === ModerationDecision.RESTORED)
    ) {
      throw new ConflictException(
        'This flag was already decided. Only a removal can be restored.',
      );
    }
    const needsTarget =
      decision === ModerationDecision.REMOVED ||
      decision === ModerationDecision.RESTORED ||
      dto.alsoRemove === true;
    if (needsTarget && !flag.targetId) {
      throw new BadRequestException(
        'This was blocked before it was posted, so there is nothing to remove or restore.',
      );
    }
    const needsAuthor =
      decision === ModerationDecision.WARNED ||
      decision === ModerationDecision.SUSPENDED;
    if (needsAuthor && !flag.authorId) {
      throw new BadRequestException('This content has no author to act on.');
    }

    const target: ActionTarget | null = flag.targetId
      ? {
          targetType: flag.targetType,
          targetId: flag.targetId,
          field: flag.field,
          authorId: flag.authorId,
        }
      : null;
    const removeOptions = {
      notify: true,
      noteToAuthor: dto.noteToAuthor ?? null,
      purgeMedia: dto.purgeMedia === true,
    };

    // Whether content actually went down here: the audit row says so, and
    // restore trusts it. Content that was already gone (an author's own
    // deletion) must not be recorded as removed by moderation.
    let removed = false;
    switch (decision) {
      case ModerationDecision.REMOVED:
        if (target) removed = await this.actions.remove(target, removeOptions);
        break;
      case ModerationDecision.RESTORED:
        if (target) await this.actions.restore(target);
        break;
      case ModerationDecision.WARNED:
        {
          // A removal notice carries the note, so a second notice would
          // repeat it; but content already gone sends none, so warn then.
          removed =
            target && dto.alsoRemove
              ? await this.actions.remove(target, removeOptions)
              : false;
          if (!removed && flag.authorId) {
            this.actions.warn(flag.authorId, dto.noteToAuthor);
          }
        }
        break;
      case ModerationDecision.SUSPENDED:
        // Suspend first: it refuses some accounts (banned, being deleted),
        // and then nothing should have been taken down either.
        if (flag.authorId) {
          await this.adminUsers.suspendUser(flag.authorId, dto.note);
        }
        if (target && dto.alsoRemove) {
          removed = await this.actions.remove(target, {
            ...removeOptions,
            notify: false,
          });
        }
        break;
      case ModerationDecision.DISMISSED:
        // A false positive: undo what the machine did on its own, where it can
        // be undone. Content a person removed stays removed.
        if (target && flag.autoAction !== ModerationAutoAction.NONE) {
          await this.actions.restore(target).catch((err: unknown) => {
            // An expected refusal (a cleared image, content since deleted)
            // still lets the dismissal through. Anything else is a failure:
            // the flag stays open rather than closing over hidden content.
            if (!(err instanceof HttpException)) throw err;
            this.logger.warn(
              `Dismissed flag ${flag.id}: could not undo the automatic ${flag.autoAction}: ${errorMessage(err)}`,
            );
          });
        }
        break;
    }

    await this.close(
      {
        targetType: flag.targetType,
        targetId: flag.targetId,
        flagId: flag.id,
      },
      { decision, removed },
      dto.note ?? null,
      context,
    );
  }

  /** The same decision on several flags; each one independently. */
  async bulk(dto: BulkContentFlagDto, context: DecisionContext) {
    const results: Array<{ id: string; ok: boolean; error?: string }> = [];
    for (const id of new Set(dto.ids)) {
      try {
        // Not decide(): nobody reads a detail per flag here.
        await this.applyDecision(
          id,
          { decision: dto.decision, note: dto.note },
          context,
        );
        results.push({ id, ok: true });
      } catch (err: unknown) {
        results.push({ id, ok: false, error: errorMessage(err) });
      }
    }
    return {
      succeeded: results.filter((r) => r.ok).length,
      failed: results.filter((r) => !r.ok).length,
      results,
    };
  }

  /**
   * Acts on the content a user report is about: the Reports page's Remove,
   * Restore and Warn. Closes the report, and any open flags on the content,
   * the same way a flag decision does.
   */
  async actOnReport(
    reportId: string,
    action: ReportContentAction,
    options: {
      noteToAuthor?: string;
      note?: string;
      /** The report's resolution text; falls back to `note`. */
      resolution?: string;
      /** Saved on the report, as the Reports page's Resolve does. */
      internalNotes?: string;
    },
    context: DecisionContext,
  ): Promise<{ ok: true }> {
    const report = await this.prisma.report.findUnique({
      where: { id: reportId },
      select: { targetType: true, targetId: true },
    });
    if (!report) throw new NotFoundException('Report not found.');
    const targetType = MODERATION_TARGET[report.targetType];
    if (!targetType) {
      throw new BadRequestException(
        `A reported ${report.targetType.toLowerCase()} cannot be acted on from here.`,
      );
    }
    if (targetType === ModerationTargetType.PROFILE && action !== 'WARN') {
      throw new BadRequestException(
        'An account is warned or suspended, not removed. Open it under Users to suspend it.',
      );
    }
    const authorId = await this.actions.authorOf(targetType, report.targetId);
    const target: ActionTarget = {
      targetType,
      targetId: report.targetId,
      // A report is about the whole item.
      field: targetType === ModerationTargetType.COMMUNITY ? 'name' : 'text',
      authorId,
    };

    let decision: ModerationDecision;
    let removed = false;
    if (action === 'REMOVE') {
      removed = await this.actions.remove(target, {
        notify: true,
        noteToAuthor: options.noteToAuthor ?? null,
      });
      decision = ModerationDecision.REMOVED;
    } else if (action === 'RESTORE') {
      await this.actions.restore(target);
      decision = ModerationDecision.RESTORED;
    } else {
      if (!authorId) {
        throw new BadRequestException('This content has no author to warn.');
      }
      this.actions.warn(authorId, options.noteToAuthor);
      decision = ModerationDecision.WARNED;
    }

    await this.close(
      {
        targetType,
        targetId: report.targetId,
        reportId,
        reportFields: {
          ...(options.resolution ? { resolution: options.resolution } : {}),
          ...(options.internalNotes !== undefined
            ? { internalNotes: options.internalNotes || null }
            : {}),
        },
      },
      { decision, removed },
      options.note || options.resolution || null,
      context,
    );
    return { ok: true };
  }

  /**
   * Closes everything open about one piece of content after a decision: the
   * flag decided on, every other OPEN flag on the same content, and every
   * open user report on it, with an audit row. One transaction, so the queue
   * never shows a half-closed item.
   */
  private async close(
    subject: {
      targetType: ModerationTargetType;
      targetId: string | null;
      flagId?: string;
      reportId?: string;
      /** Written on `reportId` itself, whatever the decision. */
      reportFields?: { resolution?: string; internalNotes?: string | null };
    },
    outcome: {
      decision: ModerationDecision;
      /** Content was taken down: restore relies on this record. */
      removed: boolean;
    },
    note: string | null,
    context: DecisionContext,
  ): Promise<void> {
    const { decision } = outcome;
    const now = new Date();
    const flagStatus =
      decision === ModerationDecision.DISMISSED
        ? ModerationFlagStatus.DISMISSED
        : ModerationFlagStatus.ACTIONED;
    const flagData = {
      status: flagStatus,
      decision,
      decisionNote: note,
      reviewedById: context.adminId,
      reviewedAt: now,
    };
    const flagScope: Prisma.ModerationFlagWhereInput[] = [];
    if (subject.flagId) flagScope.push({ id: subject.flagId });
    if (subject.targetId) {
      flagScope.push({
        targetType: subject.targetType,
        targetId: subject.targetId,
        status: ModerationFlagStatus.OPEN,
      });
    }
    const reportType = REPORT_TARGET[subject.targetType];
    const reportScope: Prisma.ReportWhereInput[] = [];
    if (subject.reportId) reportScope.push({ id: subject.reportId });
    if (subject.targetId && reportType) {
      reportScope.push({
        targetType: reportType,
        targetId: subject.targetId,
        status: { in: OPEN_REPORT_STATUSES },
      });
    }
    // Restoring is undoing an earlier decision: the reports were closed then.
    const closeReports =
      decision !== ModerationDecision.RESTORED && reportScope.length > 0;

    const newValue: Prisma.InputJsonObject = {
      decision,
      [AUDIT_REMOVED_KEY]: outcome.removed,
      ...(subject.flagId ? { flagId: subject.flagId } : {}),
      ...(subject.reportId ? { reportId: subject.reportId } : {}),
      ...(note ? { note } : {}),
    };

    const reportFields = subject.reportFields ?? {};
    const ownReportUpdate =
      subject.reportId && Object.keys(reportFields).length > 0
        ? [
            this.prisma.report.update({
              where: { id: subject.reportId },
              data: reportFields,
            }),
          ]
        : [];

    await this.prisma.$transaction([
      ...(flagScope.length > 0
        ? [
            this.prisma.moderationFlag.updateMany({
              where: { OR: flagScope },
              data: flagData,
            }),
          ]
        : []),
      ...(closeReports
        ? [
            this.prisma.report.updateMany({
              where: { OR: reportScope },
              data: {
                status:
                  decision === ModerationDecision.DISMISSED
                    ? ReportStatus.REJECTED
                    : ReportStatus.RESOLVED,
                actionTaken: decision,
                resolution: note?.slice(0, 500) ?? null,
                resolvedAt: now,
                resolvedBy: context.adminId,
              },
            }),
          ]
        : []),
      // After the bulk close, so a typed resolution wins over the note.
      ...ownReportUpdate,
      this.prisma.auditLog.create({
        data: {
          adminId: context.adminId,
          action: `CONTENT_${decision}`,
          targetType: subject.targetType,
          targetId: subject.targetId,
          oldValue: Prisma.JsonNull,
          newValue,
        },
      }),
    ]);
  }

  // ── presentation ───────────────────────────────────────────────────────

  private present(row: FlagRow, authors: Map<string, FlagAuthor>) {
    const isConfession = row.targetType === ModerationTargetType.CONFESSION;
    const { authorId, ...rest } = row;
    return {
      ...rest,
      author:
        authorId && !isConfession ? (authors.get(authorId) ?? null) : null,
      authorHidden: isConfession && authorId !== null,
    };
  }

  /** The authors of these flags, except confession authors. */
  private async authorsOf(rows: FlagRow[]): Promise<Map<string, FlagAuthor>> {
    const ids = [
      ...new Set(
        rows
          .filter((r) => r.targetType !== ModerationTargetType.CONFESSION)
          .map((r) => r.authorId)
          .filter((id): id is string => id !== null),
      ),
    ];
    if (ids.length === 0) return new Map();
    const users = await this.prisma.user.findMany({
      where: { id: { in: ids } },
      select: {
        id: true,
        username: true,
        displayName: true,
        avatar: true,
        accountStatus: true,
      },
    });
    return new Map(users.map((u) => [u.id, u]));
  }

  private async authorHistory(authorId: string) {
    // Never counting confession flags: a count that moved with them would
    // tell the reviewer which account wrote a flagged confession.
    const mine: Prisma.ModerationFlagWhereInput = {
      authorId,
      targetType: { not: ModerationTargetType.CONFESSION },
    };
    const [flags, openFlags, decided, reportsAgainstProfile] =
      await Promise.all([
        this.prisma.moderationFlag.count({ where: mine }),
        this.prisma.moderationFlag.count({
          where: { ...mine, status: ModerationFlagStatus.OPEN },
        }),
        this.prisma.moderationFlag.groupBy({
          by: ['decision'],
          where: { ...mine, decision: { not: null } },
          _count: { _all: true },
        }),
        this.prisma.report.count({
          where: { targetType: ReportTargetType.USER, targetId: authorId },
        }),
      ]);
    return {
      flags,
      openFlags,
      decisions: Object.fromEntries(
        decided.map((d) => [d.decision ?? 'NONE', d._count._all]),
      ),
      reportsAgainstProfile,
    };
  }

  /** The image a flag is about, signed for a reviewer. */
  private async flaggedImage(row: FlagRow): Promise<{
    url: string | null;
    mimeType: string | null;
  } | null> {
    let key: string | null = null;
    let mimeType: string | null = null;
    if (row.mediaId) {
      const media = await this.prisma.media.findUnique({
        where: { id: row.mediaId },
        select: { objectKey: true, mimeType: true },
      });
      if (!media) return { url: null, mimeType: null };
      key = media.objectKey;
      mimeType = media.mimeType;
    }
    if (!key) return null;
    return { url: await this.sign(key), mimeType };
  }

  private async sign(ref: string | null | undefined): Promise<string | null> {
    if (!ref) return null;
    if (/^https?:\/\//.test(ref)) return ref; // a platform preset
    try {
      return await this.storage.getReviewerSignedUrl(
        stripMediaPrefix(ref),
        REVIEW_URL_TTL_SECONDS,
      );
    } catch (err: unknown) {
      this.logger.warn(`Could not sign a review image: ${errorMessage(err)}`);
      return null;
    }
  }

  /** The content as it stands now: it may have been edited or removed. */
  private async preview(targetType: ModerationTargetType, targetId: string) {
    switch (targetType) {
      case ModerationTargetType.POST: {
        const post = await this.prisma.post.findUnique({
          where: { id: targetId },
          select: {
            id: true,
            text: true,
            createdAt: true,
            deletedAt: true,
            communityId: true,
            media: {
              select: { id: true, objectKey: true, mimeType: true },
              orderBy: { order: 'asc' },
            },
          },
        });
        if (!post) return { exists: false as const };
        const media = await Promise.all(
          post.media.map(async (m) => ({
            id: m.id,
            mimeType: m.mimeType,
            url: await this.sign(m.objectKey),
          })),
        );
        return {
          exists: true as const,
          kind: 'post' as const,
          text: post.text,
          removed: post.deletedAt !== null,
          createdAt: post.createdAt,
          communityId: post.communityId,
          media,
        };
      }
      case ModerationTargetType.COMMENT: {
        const comment = await this.prisma.comment.findUnique({
          where: { id: targetId },
          select: {
            text: true,
            isDeleted: true,
            postId: true,
            createdAt: true,
          },
        });
        if (!comment) return { exists: false as const };
        return {
          exists: true as const,
          kind: 'comment' as const,
          text: comment.text,
          removed: comment.isDeleted,
          postId: comment.postId,
          createdAt: comment.createdAt,
        };
      }
      case ModerationTargetType.CONFESSION: {
        const confession = await this.prisma.confession.findUnique({
          where: { id: targetId },
          select: {
            content: true,
            status: true,
            createdAt: true,
            profile: { select: { handle: true } },
          },
        });
        if (!confession) return { exists: false as const };
        return {
          exists: true as const,
          kind: 'confession' as const,
          text: confession.content,
          status: confession.status,
          removed: confession.status !== 'VISIBLE',
          handle: confession.profile?.handle ?? null,
          createdAt: confession.createdAt,
        };
      }
      case ModerationTargetType.COMMUNITY: {
        const community = await this.prisma.community.findUnique({
          where: { id: targetId },
          select: {
            name: true,
            description: true,
            slug: true,
            avatarKey: true,
            coverKey: true,
            deletedAt: true,
          },
        });
        if (!community) return { exists: false as const };
        return {
          exists: true as const,
          kind: 'community' as const,
          name: community.name,
          description: community.description,
          slug: community.slug,
          removed: community.deletedAt !== null,
          avatarUrl: await this.sign(community.avatarKey),
          coverUrl: await this.sign(community.coverKey),
        };
      }
      case ModerationTargetType.PROFILE: {
        const user = await this.prisma.user.findUnique({
          where: { id: targetId },
          select: {
            username: true,
            displayName: true,
            bio: true,
            avatar: true,
            cover: true,
            accountStatus: true,
          },
        });
        if (!user) return { exists: false as const };
        return {
          exists: true as const,
          kind: 'profile' as const,
          username: user.username,
          displayName: user.displayName,
          bio: user.bio,
          accountStatus: user.accountStatus,
          avatarUrl: await this.sign(user.avatar),
          // A cover can be a CSS gradient rather than an image.
          coverUrl: looksLikeImageRef(user.cover)
            ? await this.sign(user.cover)
            : null,
        };
      }
      case ModerationTargetType.CAMPUS_EVENT: {
        const event = await this.prisma.campusEvent.findUnique({
          where: { id: targetId },
          select: {
            title: true,
            description: true,
            hostedBy: true,
            venue: true,
            status: true,
            posterUrl: true,
            deletedAt: true,
            startTime: true,
          },
        });
        if (!event) return { exists: false as const };
        return {
          exists: true as const,
          kind: 'campus_event' as const,
          title: event.title,
          description: event.description,
          hostedBy: event.hostedBy,
          venue: event.venue,
          status: event.status,
          startTime: event.startTime,
          removed: event.deletedAt !== null,
          posterUrl: await this.sign(event.posterUrl),
        };
      }
    }
  }
}

function looksLikeImageRef(value: string | null): value is string {
  return (
    value !== null &&
    !value.includes('gradient(') &&
    !value.startsWith('#') &&
    !value.startsWith('data:')
  );
}

/** A query-string value narrowed to one of an enum's members, or undefined. */
function enumValue<T extends Record<string, string>>(
  values: T,
  raw: string | undefined,
  name: string,
): T[keyof T] | undefined {
  if (raw === undefined || raw === '' || raw === 'ALL') return undefined;
  const found = Object.values(values).find((v) => v === raw);
  if (!found) throw new BadRequestException(`Unknown ${name}.`);
  return found as T[keyof T];
}
