import { Injectable } from '@nestjs/common';
import {
  ACTIVE_AFFILIATION_SELECT,
  activeAffiliationCollegeId,
} from '../common/campus/campus-access.service';
import { PrismaService } from '../prisma/prisma.service';
import { ConfessionStatus, ReportTargetType } from '@prisma/client';
import { ActivityAuthorizationService } from '../activities/activity-authorization.service';

@Injectable()
export class ReportTargetResolver {
  constructor(
    private readonly prisma: PrismaService,
    private readonly activityPolicy: ActivityAuthorizationService,
  ) {}

  /**
   * Fast check if a report target exists in DB.
   *
   * `reporterId` scopes the ACTIVITY check to what that user may actually see.
   * Without it this method is an existence oracle: "report" answers 404 for an
   * unknown id and 201 for a known one, so anyone could probe ids and learn
   * whether a private activity exists — precisely what the visibility policy
   * withholds everywhere else. Reporting something you cannot see is not a real
   * use case, so the narrower check costs nothing.
   */
  async exists(
    targetType: ReportTargetType,
    targetId: string,
    reporterId?: string,
  ): Promise<boolean> {
    switch (targetType) {
      case ReportTargetType.POST: {
        const post = await this.prisma.post.findUnique({
          where: { id: targetId },
          select: { id: true },
        });
        return !!post;
      }
      case ReportTargetType.COMMENT: {
        const comment = await this.prisma.comment.findUnique({
          where: { id: targetId },
          select: { id: true },
        });
        return !!comment;
      }
      case ReportTargetType.COMMUNITY: {
        const comm = await this.prisma.community.findUnique({
          where: { id: targetId },
          select: { id: true },
        });
        return !!comm;
      }
      case ReportTargetType.ACTIVITY: {
        // COLLEGE_ONLY visibility follows the ACTIVE affiliation, as on the
        // detail endpoint, not the `User.collegeId` mirror.
        const reporter = reporterId
          ? await this.prisma.user.findUnique({
              where: { id: reporterId },
              select: {
                id: true,
                collegeAffiliation: { select: ACTIVE_AFFILIATION_SELECT },
              },
            })
          : null;
        const viewer = reporter
          ? {
              id: reporter.id,
              collegeId: activeAffiliationCollegeId(
                reporter.collegeAffiliation,
              ),
            }
          : null;
        const activity = await this.prisma.crewActivity.findFirst({
          where: {
            AND: [
              { id: targetId, deletedAt: null },
              // Same policy the detail endpoint applies, so the two agree on
              // what this user is allowed to know exists.
              this.activityPolicy.accessWhere(viewer),
            ],
          },
          select: { id: true },
        });
        return !!activity;
      }
      case ReportTargetType.CONFESSION: {
        // Visible to the reporter only on their own ACTIVE campus, and not once
        // removed. A confession elsewhere answers exactly like a missing one,
        // so reporting cannot be used to probe other campuses.
        if (!reporterId) return false;
        const reporter = await this.prisma.user.findUnique({
          where: { id: reporterId },
          select: {
            collegeAffiliation: { select: ACTIVE_AFFILIATION_SELECT },
          },
        });
        const collegeId = activeAffiliationCollegeId(
          reporter?.collegeAffiliation,
        );
        if (!collegeId) return false;
        const confession = await this.prisma.confession.findFirst({
          where: {
            id: targetId,
            collegeId,
            status: { not: ConfessionStatus.REMOVED },
          },
          select: { id: true },
        });
        return !!confession;
      }
      case ReportTargetType.USER: {
        const user = await this.prisma.user.findUnique({
          where: { id: targetId },
          select: { id: true },
        });
        return !!user;
      }
      case ReportTargetType.MESSAGE: {
        const msg = await this.prisma.message.findUnique({
          where: { id: targetId },
          select: { id: true },
        });
        return !!msg;
      }
      case ReportTargetType.GROUP: {
        const conv = await this.prisma.conversation.findUnique({
          where: { id: targetId },
          select: { id: true },
        });
        return !!conv;
      }
      default:
        return false;
    }
  }

  /** With what it said before it was unsent, while that is still kept. */
  private async reportedMessage(id: string) {
    const row = await this.prisma.message.findUnique({
      where: { id },
      select: {
        id: true,
        payload: true,
        createdAt: true,
        senderId: true,
        unsent: { select: { payload: true } },
      },
    });
    if (!row) return null;
    const { unsent, ...message } = row;
    return { ...message, payload: unsent?.payload ?? message.payload };
  }

  /**
   * Hydrates preview payload for Super Admin Portal review
   */
  async resolveAndFetch(targetType: ReportTargetType, targetId: string) {
    switch (targetType) {
      case ReportTargetType.POST:
        return this.prisma.post.findUnique({
          where: { id: targetId },
          select: {
            id: true,
            text: true,
            createdAt: true,
            author: {
              select: {
                id: true,
                username: true,
                displayName: true,
                avatar: true,
              },
            },
          },
        });
      case ReportTargetType.COMMENT:
        return this.prisma.comment.findUnique({
          where: { id: targetId },
          select: {
            id: true,
            text: true,
            createdAt: true,
            author: {
              select: {
                id: true,
                username: true,
                displayName: true,
                avatar: true,
              },
            },
          },
        });
      case ReportTargetType.COMMUNITY:
        return this.prisma.community.findUnique({
          where: { id: targetId },
          select: {
            id: true,
            name: true,
            slug: true,
            description: true,
            memberCount: true,
          },
        });
      case ReportTargetType.ACTIVITY:
        return this.prisma.crewActivity.findUnique({
          where: { id: targetId },
          select: { id: true, title: true, location: true, startDate: true },
        });
      case ReportTargetType.USER:
        return this.prisma.user.findUnique({
          where: { id: targetId },
          select: {
            id: true,
            username: true,
            displayName: true,
            avatar: true,
            email: true,
            accountStatus: true,
          },
        });
      case ReportTargetType.MESSAGE:
        return this.reportedMessage(targetId);
      case ReportTargetType.GROUP:
        return this.prisma.conversation.findUnique({
          where: { id: targetId },
          select: { id: true, name: true, type: true, createdAt: true },
        });
      case ReportTargetType.CONFESSION:
        // The handle only. A report view is a read that is never audited, so it
        // must not carry the account behind an anonymous author; a moderator
        // who needs it asks for it through the reveal-author action, which
        // requires a reason and writes an audit row.
        return this.prisma.confession.findUnique({
          where: { id: targetId },
          select: {
            id: true,
            content: true,
            status: true,
            reportCount: true,
            relateCount: true,
            createdAt: true,
            collegeId: true,
            profile: { select: { handle: true } },
          },
        });
      default:
        return null;
    }
  }
}
