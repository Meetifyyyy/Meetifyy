-- Links every existing message to the upload record its attachment is, so
-- "is this chat file in use?" is answered by Message.attachmentMediaId alone
-- (the abandoned-upload sweep relies on it). New sends set it themselves.
--
-- Data only, and only fills a column that was always NULL: the previous
-- release neither reads nor writes it, so it is safe to roll back past.
--
-- The key is taken from payload.mediaUrl in each form a client sends:
-- `/api/media/<key>` (relative or absolute), a bare key, or a storage host
-- URL. A form that names nothing stored here simply matches no Media row.
UPDATE "Message" AS msg
SET "attachmentMediaId" = m."id"
FROM (
  SELECT x."id" AS message_id,
         CASE
           WHEN p ~ '/api/media/[a-zA-Z0-9_-]+/[a-zA-Z0-9._-]+$'
             THEN substring(p FROM '/api/media/([a-zA-Z0-9_-]+/[a-zA-Z0-9._-]+)$')
           WHEN p ~ '^[a-zA-Z0-9_-]+/[a-zA-Z0-9._-]+$'
             THEN p
           ELSE substring(p FROM '^https?://[^/]+/([a-zA-Z0-9_-]+/[a-zA-Z0-9._-]+)$')
         END AS object_key
  FROM (
    SELECT "id", split_part(split_part("payload"->>'mediaUrl', '?', 1), '#', 1) AS p
    FROM "Message"
    WHERE "attachmentMediaId" IS NULL
      AND "payload" IS NOT NULL
      AND jsonb_typeof("payload") = 'object'
      AND COALESCE("payload"->>'mediaUrl', '') <> ''
  ) AS x
) AS named
JOIN "Media" AS m ON m."objectKey" = named.object_key
WHERE msg."id" = named.message_id;
