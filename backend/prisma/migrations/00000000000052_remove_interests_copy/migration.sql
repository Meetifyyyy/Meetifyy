-- The Interests feature (and Settings > Interests & Topics) was removed on
-- 2026-12-02. Two published texts still mentioned it:
--   1. the "How do I change my profile information?" Help article pointed
--      people at the removed settings panel;
--   2. the Privacy Policy listed interests among the profile information we
--      process, which is no longer collected or used.
--
-- Data only, no schema change. Each is a surgical replace() of one phrase, so
-- text an admin has since edited keeps every other word, and a database where
-- the phrase is already gone (or the row is missing) is a no-op. Idempotent:
-- a second run matches nothing.
--
-- Help: `updatedAt` is left alone on purpose. Earlier content migrations use
-- "updatedAt" = "createdAt" as the "never edited by an admin" marker, and this
-- must not change that.
--
-- Privacy Policy: as in migration 37, the current published version is edited
-- in place. It narrows what we say we collect, so no new version is published
-- and requiresAcknowledgement is untouched: nobody is put behind the consent
-- gate. The bundled fallback copy in
-- frontend/src/features/info/pages/legalDocuments.js has the same edit.
--
-- The User.interests and UserSettings.showCollegeOnProfile columns are NOT
-- dropped here: the previous release still reads them, and a rollback reverts
-- the image but not the schema. They go in a later migration.
-- Plain UPDATEs: no CONCURRENTLY, no schema-qualified names.

UPDATE "HelpArticle"
SET "body" = replace(
  "body",
  E'\n<li><strong>Interests:</strong> Settings, then <strong>Interests &amp; Topics</strong>. These shape your feed and who is suggested to you.</li>',
  ''
)
WHERE "slug" = 'how-do-i-change-my-profile-information'
  AND position('<strong>Interests:</strong>' IN "body") > 0;

UPDATE "LegalDocumentVersion"
SET "content" = replace(
  "content",
  'such as gender, biography, interests, location, and profile',
  'such as gender, biography, location, and profile'
)
WHERE "documentType" = 'PRIVACY_POLICY'
  AND "isCurrent" = true
  AND position('biography, interests, location' IN "content") > 0;
