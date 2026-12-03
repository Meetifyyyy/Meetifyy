import {
  Injectable,
  Logger,
  OnModuleDestroy,
  OnModuleInit,
  Optional,
} from '@nestjs/common';
import { ModerationTargetType, Prisma, ReportTargetType } from '@prisma/client';
import { errorMessage } from '../common/utils/error.util';
import { traceBackground } from '../observability/background-trace';
import { PrismaService } from '../prisma/prisma.service';
import { RedisService } from '../redis/redis.service';
import { runOnOneReplica } from '../redis/run-on-one-replica';
import { eraseCutoff, heldEraseCutoff } from './content-retention.policy';

/** How one kind of deleted content is found and erased. */
interface ErasableContent {
  /** The name reports, flags and the audit log use for it. */
  type: string;
  report?: ReportTargetType;
  flag?: ModerationTargetType;
  /** Rows `t` that are deleted and still hold their text. */
  from: Prisma.Sql;
  id: Prisma.Sql;
  removedAt: Prisma.Sql;
  /** Erases the rows in `due`, returning each "id". */
  erase: Prisma.Sql;
  /**
   * Hides what was written inside it. Only a moderator's takedown leaves that
   * live, so that it can be undone; erasing ends that. Listed after its parent
   * below, it is then erased in the same sweep.
   */
  hideInside?: Prisma.Sql;
}

/**
 * Every kind of content a person can delete, by Prisma model. Adding a
 * deletable model without an entry here fails content-retention.spec.ts.
 */
export const ERASABLE_CONTENT: Readonly<Record<string, ErasableContent>> = {
  Community: {
    type: 'COMMUNITY',
    report: ReportTargetType.COMMUNITY,
    flag: ModerationTargetType.COMMUNITY,
    from: Prisma.sql`"Community" t WHERE t."deletedAt" IS NOT NULL AND t."name" <> ''`,
    id: Prisma.sql`t."id"`,
    removedAt: Prisma.sql`t."deletedAt"`,
    // The slug is made from the name, and has to stay unique.
    erase: Prisma.sql`UPDATE "Community" x
      SET "name" = '', "description" = NULL, "slug" = 'deleted-' || x."id"
      FROM due WHERE x."id" = due."id" AND x."deletedAt" IS NOT NULL RETURNING x."id"`,
    hideInside: Prisma.sql`UPDATE "Post" x SET "deletedAt" = k."deletedAt"
      FROM erased JOIN "Community" k ON k."id" = erased."id"
      WHERE x."communityId" = k."id" AND x."deletedAt" IS NULL`,
  },
  Post: {
    type: 'POST',
    report: ReportTargetType.POST,
    flag: ModerationTargetType.POST,
    from: Prisma.sql`"Post" t WHERE t."deletedAt" IS NOT NULL AND t."text" <> ''`,
    id: Prisma.sql`t."id"`,
    removedAt: Prisma.sql`t."deletedAt"`,
    erase: Prisma.sql`UPDATE "Post" x SET "text" = '', "mentions" = NULL
      FROM due WHERE x."id" = due."id" AND x."deletedAt" IS NOT NULL RETURNING x."id"`,
    hideInside: Prisma.sql`UPDATE "Comment" x SET "isDeleted" = true, "deletedAt" = p."deletedAt"
      FROM erased JOIN "Post" p ON p."id" = erased."id"
      WHERE x."postId" = p."id" AND NOT x."isDeleted"`,
  },
  Comment: {
    type: 'COMMENT',
    report: ReportTargetType.COMMENT,
    flag: ModerationTargetType.COMMENT,
    from: Prisma.sql`"Comment" t WHERE t."isDeleted" AND t."deletedAt" IS NOT NULL AND t."text" <> ''`,
    id: Prisma.sql`t."id"`,
    removedAt: Prisma.sql`t."deletedAt"`,
    erase: Prisma.sql`UPDATE "Comment" x SET "text" = '', "mentions" = NULL
      FROM due WHERE x."id" = due."id" AND x."isDeleted" RETURNING x."id"`,
  },
  Confession: {
    type: 'CONFESSION',
    report: ReportTargetType.CONFESSION,
    flag: ModerationTargetType.CONFESSION,
    from: Prisma.sql`"Confession" t WHERE t."status" = 'REMOVED' AND t."content" <> ''`,
    id: Prisma.sql`t."id"`,
    removedAt: Prisma.sql`COALESCE(t."deletedByAuthorAt", t."removedAt", t."updatedAt")`,
    erase: Prisma.sql`UPDATE "Confession" x SET "content" = '', "contentHash" = ''
      FROM due WHERE x."id" = due."id" AND x."status" = 'REMOVED' RETURNING x."id"`,
  },
  CampusEvent: {
    type: 'CAMPUS_EVENT',
    flag: ModerationTargetType.CAMPUS_EVENT,
    from: Prisma.sql`"CampusEvent" t WHERE t."deletedAt" IS NOT NULL AND t."title" <> ''`,
    id: Prisma.sql`t."id"`,
    removedAt: Prisma.sql`t."deletedAt"`,
    erase: Prisma.sql`UPDATE "CampusEvent" x
      SET "title" = '', "description" = NULL, "hostedBy" = '', "venue" = NULL, "registrationUrl" = NULL
      FROM due WHERE x."id" = due."id" AND x."deletedAt" IS NOT NULL RETURNING x."id"`,
  },
  // Unsending erases a private message at once. Only a reported one is kept
  // here, where no chat query can return it.
  UnsentMessage: {
    type: 'MESSAGE',
    report: ReportTargetType.MESSAGE,
    from: Prisma.sql`"UnsentMessage" t WHERE TRUE`,
    id: Prisma.sql`t."messageId"`,
    removedAt: Prisma.sql`t."unsentAt"`,
    erase: Prisma.sql`DELETE FROM "UnsentMessage" x USING due
      WHERE x."messageId" = due."id" RETURNING x."messageId" AS "id"`,
  },
};

/** Erases deleted content once it is due. See content-retention.policy.ts. */
@Injectable()
export class ContentRetentionService implements OnModuleInit, OnModuleDestroy {
  private static readonly SWEEP_INTERVAL_MS = 24 * 60 * 60 * 1000;
  private static readonly LOCK_TTL_MS = 15 * 60 * 1000;
  static readonly BATCH = 500;

  private readonly logger = new Logger(ContentRetentionService.name);
  private timer: NodeJS.Timeout | null = null;

  constructor(
    private readonly prisma: PrismaService,
    @Optional() private readonly redis?: RedisService,
  ) {}

  onModuleInit(): void {
    // Not awaited: a first pass over old deletions must not hold up the boot.
    void this.sweepOnOneReplica();
    this.timer = setInterval(
      () =>
        void traceBackground(
          { name: 'task content.retention-sweep', op: 'task' },
          () => this.sweepOnOneReplica(),
        ),
      ContentRetentionService.SWEEP_INTERVAL_MS,
    );
    this.timer.unref?.();
  }

  onModuleDestroy(): void {
    if (this.timer) clearInterval(this.timer);
  }

  private async sweepOnOneReplica(): Promise<void> {
    try {
      await runOnOneReplica(
        this.redis,
        'content:retention-sweep',
        ContentRetentionService.LOCK_TTL_MS,
        () => this.sweep(),
      );
    } catch (err: unknown) {
      this.logger.warn(`content retention sweep failed: ${errorMessage(err)}`);
    }
  }

  /** One pass over every kind of content. One kind failing skips only itself. */
  async sweep(now: Date = new Date()): Promise<Record<string, number>> {
    const erased: Record<string, number> = {};
    for (const [model, content] of Object.entries(ERASABLE_CONTENT)) {
      try {
        let total = 0;
        let batch: number;
        do {
          batch = await this.eraseBatch(content, now);
          total += batch;
        } while (batch === ContentRetentionService.BATCH);
        if (total > 0) erased[model] = total;
      } catch (err: unknown) {
        this.logger.warn(`could not erase ${model}: ${errorMessage(err)}`);
      }
    }
    if (Object.keys(erased).length > 0) {
      this.logger.log(`content.erased ${JSON.stringify(erased)}`);
    }
    return erased;
  }

  private async eraseBatch(c: ErasableContent, now: Date): Promise<number> {
    const before = (cutoff: Date) =>
      Prisma.sql`${c.removedAt} < (${cutoff}::timestamptz AT TIME ZONE 'UTC')`;
    const reported = c.report
      ? Prisma.sql`EXISTS (SELECT 1 FROM "Report" r
          WHERE r."targetType" = ${c.report}::"ReportTargetType" AND r."targetId" = ${c.id})`
      : Prisma.sql`FALSE`;
    const flagged = c.flag
      ? Prisma.sql`EXISTS (SELECT 1 FROM "ModerationFlag" f
          WHERE f."targetType" = ${c.flag}::"ModerationTargetType" AND f."targetId" = ${c.id})`
      : Prisma.sql`FALSE`;
    // Admin routes without a type of their own are logged as SYSTEM.
    const moderated = Prisma.sql`EXISTS (SELECT 1 FROM "AuditLog" a
      WHERE a."targetType" IN (${c.type}, 'SYSTEM') AND a."targetId" = ${c.id})`;

    // A flag's excerpt is a copy of the text, so it goes too. A CRITICAL one is
    // evidence that may have to be produced, and stays, as in the account purge.
    const excerpts = c.flag
      ? Prisma.sql`, excerpts AS (
          UPDATE "ModerationFlag" f SET "excerpt" = NULL FROM erased
          WHERE f."targetType" = ${c.flag}::"ModerationTargetType"
            AND f."targetId" = erased."id"
            AND f."severity" <> 'CRITICAL')`
      : Prisma.empty;
    // The message's file is let go together with its text.
    const attachments =
      c.type === 'MESSAGE'
        ? Prisma.sql`, attachments AS (
            UPDATE "Message" m SET "attachmentMediaId" = NULL FROM erased
            WHERE m."id" = erased."id")`
        : Prisma.empty;

    // A post shared into a chat is copied into the message.
    const copies =
      c.type === 'POST'
        ? Prisma.sql`, copies AS (
            UPDATE "Message" m
            SET "payload" = jsonb_set(m."payload", '{inviteData,post}',
              jsonb_build_object('id', erased."id", 'isDeleted', true, 'deleted', true))
            FROM erased
            WHERE m."payload" #>> '{inviteData,post,id}' = erased."id")`
        : Prisma.empty;

    const inside = c.hideInside
      ? Prisma.sql`, inside AS (${c.hideInside})`
      : Prisma.empty;

    const rows = await this.prisma.$queryRaw<{ count: number }[]>(Prisma.sql`
      WITH due AS (
        SELECT ${c.id} AS "id" FROM ${c.from}
          AND ${before(eraseCutoff(now))}
          AND (${before(heldEraseCutoff(now))}
               OR NOT (${reported} OR ${flagged} OR ${moderated}))
        LIMIT ${ContentRetentionService.BATCH}
      ), erased AS (${c.erase})${excerpts}${attachments}${copies}${inside},
      -- Notifications quote what they are about.
      notifications AS (
        DELETE FROM "Notification" n USING erased WHERE n."entityId" = erased."id")
      SELECT count(*)::int AS "count" FROM erased`);
    return rows[0]?.count ?? 0;
  }
}
