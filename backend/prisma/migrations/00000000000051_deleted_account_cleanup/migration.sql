-- One-time cleanup for accounts that were permanently deleted before the purge
-- covered these steps. The purge now does all of this itself for new
-- deletions; this catches up the accounts it already finished (status DELETED
-- with purgeCompletedAt set), which it never revisits.
--
-- Data only, no schema change, and idempotent: every statement matches
-- nothing the second time. Nothing is deleted from chats: group memberships
-- are ended (as if the person had left) and the messages stay.

CREATE TEMP TABLE "_purged_users" ON COMMIT DROP AS
  SELECT "id", "purgeCompletedAt" FROM "User"
  WHERE "accountStatus" = 'DELETED' AND "purgeCompletedAt" IS NOT NULL;

-- 1. Groups a deleted account still owns: hand them to the oldest admin, then
--    the oldest remaining member (never another deleted account).
CREATE TEMP TABLE "_orphan_groups" ON COMMIT DROP AS
  SELECT c."id"
  FROM "Conversation" c
  WHERE c."type" = 'GROUP'
    AND c."ownerId" IN (SELECT "id" FROM "_purged_users");

CREATE TEMP TABLE "_group_heirs" ON COMMIT DROP AS
  SELECT DISTINCT ON (p."conversationId") p."conversationId", p."userId"
  FROM "ConversationParticipant" p
  JOIN "_orphan_groups" g ON g."id" = p."conversationId"
  JOIN "User" u ON u."id" = p."userId"
  WHERE p."leftAt" IS NULL
    AND p."deletedAt" IS NULL
    AND u."accountStatus" <> 'DELETED'
  ORDER BY p."conversationId", (p."role" = 'ADMIN') DESC, p."joinedAt" ASC;

UPDATE "Conversation" c
SET "ownerId" = h."userId"
FROM "_group_heirs" h
WHERE c."id" = h."conversationId";

UPDATE "ConversationParticipant" p
SET "role" = 'OWNER'
FROM "_group_heirs" h
WHERE p."conversationId" = h."conversationId" AND p."userId" = h."userId";

-- Nobody left to take it over: closed, as when the last member leaves.
UPDATE "Conversation"
SET "status" = 'Closed'
WHERE "id" IN (SELECT "id" FROM "_orphan_groups")
  AND "id" NOT IN (SELECT "conversationId" FROM "_group_heirs")
  AND "status" <> 'Closed';

-- 2. End the deleted accounts' remaining group memberships.
UPDATE "ConversationParticipant" p
SET "leftAt" = d."purgeCompletedAt",
    "role" = 'MEMBER',
    "unreadCount" = 0,
    "leftGroupName" = c."name",
    "leftGroupAvatarKey" = c."avatarKey"
FROM "_purged_users" d, "Conversation" c
WHERE p."userId" = d."id"
  AND c."id" = p."conversationId"
  AND c."type" = 'GROUP'
  AND p."leftAt" IS NULL;

-- 3. Personal data the accounts no longer need.
DELETE FROM "PushDevice" WHERE "userId" IN (SELECT "id" FROM "_purged_users");
DELETE FROM "UserAffinity"
WHERE "userId" IN (SELECT "id" FROM "_purged_users")
   OR "targetId" IN (SELECT "id" FROM "_purged_users");
DELETE FROM "UserOtp" WHERE "userId" IN (SELECT "id" FROM "_purged_users");
DELETE FROM "ReauthGrant" WHERE "userId" IN (SELECT "id" FROM "_purged_users");
DELETE FROM "AuthEmailChangeIntent" WHERE "userId" IN (SELECT "id" FROM "_purged_users");
DELETE FROM "EmailChangeEvent" WHERE "userId" IN (SELECT "id" FROM "_purged_users");

UPDATE "UserSession"
SET "ip" = NULL, "userAgent" = NULL, "deviceName" = NULL,
    "browser" = NULL, "os" = NULL, "providerRefresh" = NULL
WHERE "userId" IN (SELECT "id" FROM "_purged_users")
  AND ("ip" IS NOT NULL OR "userAgent" IS NOT NULL OR "deviceName" IS NOT NULL
       OR "browser" IS NOT NULL OR "os" IS NOT NULL OR "providerRefresh" IS NOT NULL);

UPDATE "LegalAcknowledgement"
SET "ip" = NULL, "userAgent" = NULL
WHERE "userId" IN (SELECT "id" FROM "_purged_users")
  AND ("ip" IS NOT NULL OR "userAgent" IS NOT NULL);
