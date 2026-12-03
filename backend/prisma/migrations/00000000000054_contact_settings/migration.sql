-- "Who can contact me" (Settings > Privacy & Security): 'everyone',
-- 'following' (people the owner follows) or 'nobody'. Additive with defaults,
-- so nothing changes for anyone and the previous release keeps working.
ALTER TABLE "UserSettings"
  ADD COLUMN "whoCanAddToGroups" TEXT NOT NULL DEFAULT 'everyone',
  ADD COLUMN "whoCanInviteToActivities" TEXT NOT NULL DEFAULT 'everyone',
  ADD COLUMN "whoCanMention" TEXT NOT NULL DEFAULT 'everyone';
