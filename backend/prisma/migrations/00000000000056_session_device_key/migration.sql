-- Ties an installed app's session to a key that cannot leave that phone.
-- Additive and nullable: existing sessions stay valid, and the previous
-- release ignores both columns.
ALTER TABLE "UserSession"
  ADD COLUMN "deviceKey" TEXT,
  ADD COLUMN "proofNonce" TEXT;

-- One signed renewal request can create one session row, never two.
CREATE UNIQUE INDEX "UserSession_proofNonce_key" ON "UserSession"("proofNonce");
