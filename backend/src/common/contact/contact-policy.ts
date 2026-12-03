import { ForbiddenException } from '@nestjs/common';
import { Prisma } from '@prisma/client';

/**
 * "Who can contact me": the one place that decides whether a person accepts a
 * group add, an activity invite or a mention from someone else. Messages are
 * never refused here: a stranger's wait in Requests (message-requests.ts).
 *
 * Every path that can do one of those asks here. Blocks and account
 * verification are separate rules, checked by their own services, and this
 * never overrides them: it can only refuse more.
 */

/** Stored in UserSettings. 'following' means people the OWNER follows. */
export const CONTACT_CHOICES = ['everyone', 'following', 'nobody'] as const;
export type ContactChoice = (typeof CONTACT_CHOICES)[number];

export type ContactAction = 'group' | 'activity' | 'mention';

/** The UserSettings column behind each action. */
const CONTACT_COLUMNS = {
  group: 'whoCanAddToGroups',
  activity: 'whoCanInviteToActivities',
  mention: 'whoCanMention',
} as const satisfies Record<ContactAction, string>;
export type ContactSettingKey = (typeof CONTACT_COLUMNS)[ContactAction];

export const CONTACT_SETTING_KEYS: readonly ContactSettingKey[] =
  Object.values(CONTACT_COLUMNS);

const CONTACT_ACTIONS = Object.keys(CONTACT_COLUMNS) as ContactAction[];

export function isContactChoice(value: unknown): value is ContactChoice {
  return (CONTACT_CHOICES as readonly unknown[]).includes(value);
}

export const CONTACT_REFUSED_CODE = 'CONTACT_NOT_ACCEPTED';

/**
 * The refusals. The same words for 'following' and 'nobody', so a refusal
 * never tells the other person which one was chosen.
 */
const REFUSAL: Record<Exclude<ContactAction, 'mention'>, [string, string]> = {
  group: [
    "This person can't be added to groups.",
    "Someone you picked can't be added to groups.",
  ],
  activity: [
    "This person isn't accepting activity invites.",
    "Someone you picked isn't accepting activity invites.",
  ],
};

export function contactRefusalMessage(
  action: Exclude<ContactAction, 'mention'>,
  asked = 1,
): string {
  return REFUSAL[action][asked > 1 ? 1 : 0];
}

/** User id → what they do not accept. Nobody who accepts everything. */
export type ContactRefusals = Map<string, ContactAction[]>;

type ContactDb = Pick<Prisma.TransactionClient, '$queryRaw'>;

type ContactRow = Record<ContactSettingKey, string> & {
  userId: string;
  followsActor: boolean;
};

function refuses(row: ContactRow, action: ContactAction): boolean {
  const choice = row[CONTACT_COLUMNS[action]];
  if (choice === 'everyone') return false;
  return !(choice === 'following' && row.followsActor);
}

/**
 * What each of `userIds` does not accept from `actorId`, in one query however
 * many people are asked about. Someone who accepts everything has no entry.
 */
export async function contactRefusals(
  db: ContactDb,
  actorId: string,
  userIds: readonly string[],
): Promise<ContactRefusals> {
  const ids = [...new Set(userIds)].filter((id) => id && id !== actorId);
  const refusals: ContactRefusals = new Map();
  if (ids.length === 0) return refusals;

  const rows = await db.$queryRaw<ContactRow[]>`
    SELECT s."userId",
           s."whoCanAddToGroups",
           s."whoCanInviteToActivities",
           s."whoCanMention",
           EXISTS (
             SELECT 1 FROM "Follow" f
             WHERE f."followerId" = s."userId" AND f."followingId" = ${actorId}
           ) AS "followsActor"
    FROM "UserSettings" s
    WHERE s."userId" IN (${Prisma.join(ids)})
      AND (s."whoCanAddToGroups" <> 'everyone'
        OR s."whoCanInviteToActivities" <> 'everyone'
        OR s."whoCanMention" <> 'everyone')`;

  for (const row of rows) {
    const refused = CONTACT_ACTIONS.filter((action) => refuses(row, action));
    if (refused.length > 0) refusals.set(row.userId, refused);
  }
  return refusals;
}

/**
 * A people picker's field for one person: what they cannot be picked for, or
 * nothing at all for someone who accepts everything. Mentions are left out; a
 * refused mention stays in the text, so nobody is unpickable for one.
 */
export function closedTo(
  refusals: ContactRefusals,
  userId: string,
): { closedTo?: ContactAction[] } {
  const actions = refusals.get(userId)?.filter((a) => a !== 'mention') ?? [];
  return actions.length > 0 ? { closedTo: actions } : {};
}

/** The people among `userIds` who do not accept `action` from `actorId`. */
export async function whoRefuses(
  db: ContactDb,
  actorId: string,
  userIds: readonly string[],
  action: ContactAction,
): Promise<Set<string>> {
  const refusals = await contactRefusals(db, actorId, userIds);
  return new Set(
    [...refusals].filter(([, r]) => r.includes(action)).map(([id]) => id),
  );
}

/** Throws the polite refusal unless every one of `userIds` accepts `action`. */
export async function assertAcceptsContact(
  db: ContactDb,
  actorId: string,
  userIds: readonly string[],
  action: Exclude<ContactAction, 'mention'>,
): Promise<void> {
  const refused = await whoRefuses(db, actorId, userIds, action);
  if (refused.size === 0) return;
  const asked = new Set(userIds.filter((id) => id !== actorId)).size;
  throw new ForbiddenException({
    statusCode: 403,
    code: CONTACT_REFUSED_CODE,
    message: contactRefusalMessage(action, asked),
  });
}

/**
 * A group invite card asks the person to join a group, so in a direct chat it
 * follows their group choice. Any other message looks nothing up.
 */
export async function assertMaySendInviteCard(
  db: ContactDb,
  conv: { type: string; isInstantMatch?: boolean | null },
  senderId: string,
  otherUserIds: readonly string[],
  hasGroupInvite: boolean,
): Promise<void> {
  if (!hasGroupInvite || conv.type !== 'DM' || conv.isInstantMatch) return;
  await assertAcceptsContact(db, senderId, otherUserIds, 'group');
}
