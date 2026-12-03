-- One rule for everything people delete: hidden at once, text erased after 30
-- days, or 180 if it was reported, flagged or moderated
-- (src/content-retention). Adds the two things it needs; both are additive, so
-- the previous release keeps working.

-- The original of an unsent message that had been reported. Any other unsent
-- message is erased at once. Its own table so that no chat query, in this
-- release or one rolled back to, can return it.
CREATE TABLE "UnsentMessage" (
    "messageId" TEXT NOT NULL,
    "payload" JSONB,
    "unsentAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "UnsentMessage_pkey" PRIMARY KEY ("messageId")
);

CREATE INDEX "UnsentMessage_unsentAt_idx" ON "UnsentMessage"("unsentAt");

ALTER TABLE "UnsentMessage" ADD CONSTRAINT "UnsentMessage_messageId_fkey" FOREIGN KEY ("messageId") REFERENCES "Message"("id") ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "UnsentMessage" ENABLE ROW LEVEL SECURITY;

-- Messages unsent before this kept their photo or file for good. Their text is
-- already gone; this only lets the job release the file.
INSERT INTO "UnsentMessage" ("messageId", "unsentAt")
SELECT "id", "createdAt" FROM "Message"
WHERE "state" = 'UNSENT' AND "attachmentMediaId" IS NOT NULL;

-- Finds the messages a post was shared into, so its copy there is erased too.
-- An expression index: schema.prisma cannot describe it.
CREATE INDEX "Message_sharedPostId_idx" ON "Message" (("payload" #>> '{inviteData,post,id}'))
WHERE "payload" #>> '{inviteData,post,id}' IS NOT NULL;

-- Set when the author deletes a confession, so a moderator cannot republish it.
-- REMOVED alone does not say who removed it.
ALTER TABLE "Confession" ADD COLUMN "deletedByAuthorAt" TIMESTAMP(3);

-- When a moderator removed it. "updatedAt" also moves when reports are counted
-- or a reaction's account is deleted, which restarted the 180 days.
ALTER TABLE "Confession" ADD COLUMN "removedAt" TIMESTAMP(3);

-- Removed with no moderation record: the author did it.
UPDATE "Confession" c SET "deletedByAuthorAt" = c."updatedAt"
WHERE c."status" = 'REMOVED'
  AND NOT EXISTS (SELECT 1 FROM "AuditLog" a WHERE a."targetId" = c."id")
  AND NOT EXISTS (SELECT 1 FROM "Report" r WHERE r."targetType" = 'CONFESSION' AND r."targetId" = c."id")
  AND NOT EXISTS (SELECT 1 FROM "ModerationFlag" f WHERE f."targetType" = 'CONFESSION' AND f."targetId" = c."id");

-- Notifications quote the comment or post they are about. Deleting one now
-- removes them; this does it for what was deleted before. SYSTEM ones tell an
-- author their own content was removed, and stay until its text is erased.
DELETE FROM "Notification" n USING "Comment" c
WHERE n."entityId" = c."id" AND c."isDeleted" AND n."type" <> 'SYSTEM';

DELETE FROM "Notification" n USING "Post" p
WHERE n."entityId" = p."id" AND p."deletedAt" IS NOT NULL AND n."type" <> 'SYSTEM';
