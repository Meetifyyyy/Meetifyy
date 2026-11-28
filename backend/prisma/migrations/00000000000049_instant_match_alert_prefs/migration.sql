-- Two switches for the Instant Match search alerts ("someone you follow" and
-- "someone from your college is looking for an Instant Match").
--
-- Additive, with defaults: the previous release never reads these columns,
-- so rolling the image back past this migration is safe.
ALTER TABLE "NotificationPreferences"
  ADD COLUMN IF NOT EXISTS "instantMatchFollowing" BOOLEAN NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS "instantMatchCollege" BOOLEAN NOT NULL DEFAULT true;
