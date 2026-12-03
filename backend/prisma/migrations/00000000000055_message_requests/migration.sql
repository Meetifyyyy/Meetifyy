-- Message requests: a direct chat a stranger started waits in the recipient's
-- Requests list until they accept it. Additive with a default: every existing
-- chat stays in the inbox, and the previous release ignores the column.
ALTER TABLE "ConversationParticipant"
  ADD COLUMN "isRequest" BOOLEAN NOT NULL DEFAULT false;
