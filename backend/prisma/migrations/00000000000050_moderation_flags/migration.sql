-- Automated content-moderation findings, reviewed by people in the admin
-- portal (see backend/src/content-moderation/).
--
-- Additive only: five new enums and one new table that the previous release
-- never reads or writes, so rolling the image back past this migration is
-- safe. Nothing existing is altered.

-- CreateEnum
CREATE TYPE "ModerationTargetType" AS ENUM ('POST', 'COMMENT', 'CONFESSION', 'COMMUNITY', 'PROFILE', 'CAMPUS_EVENT');

-- CreateEnum
CREATE TYPE "ModerationSource" AS ENUM ('RULES', 'OPENAI', 'AZURE');

-- CreateEnum
CREATE TYPE "ModerationAutoAction" AS ENUM ('NONE', 'HIDDEN', 'BLOCKED');

-- CreateEnum
CREATE TYPE "ModerationFlagStatus" AS ENUM ('OPEN', 'ACTIONED', 'DISMISSED');

-- CreateEnum
CREATE TYPE "ModerationDecision" AS ENUM ('REMOVED', 'RESTORED', 'WARNED', 'SUSPENDED', 'DISMISSED');

-- CreateTable
CREATE TABLE "ModerationFlag" (
    "id" TEXT NOT NULL,
    "targetType" "ModerationTargetType" NOT NULL,
    "targetId" TEXT,
    "mediaId" TEXT,
    "field" VARCHAR(40) NOT NULL,
    "authorId" TEXT,
    "source" "ModerationSource" NOT NULL,
    "model" VARCHAR(80),
    "scores" JSONB NOT NULL,
    "details" JSONB,
    "topCategory" VARCHAR(40) NOT NULL,
    "severity" "ReportPriority" NOT NULL,
    "autoAction" "ModerationAutoAction" NOT NULL DEFAULT 'NONE',
    "excerpt" VARCHAR(500),
    "status" "ModerationFlagStatus" NOT NULL DEFAULT 'OPEN',
    "decision" "ModerationDecision",
    "decisionNote" VARCHAR(1000),
    "reviewedById" TEXT,
    "reviewedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "ModerationFlag_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "ModerationFlag_status_severity_createdAt_idx" ON "ModerationFlag"("status", "severity", "createdAt");

-- CreateIndex
CREATE INDEX "ModerationFlag_targetType_targetId_idx" ON "ModerationFlag"("targetType", "targetId");

-- CreateIndex
CREATE INDEX "ModerationFlag_authorId_createdAt_idx" ON "ModerationFlag"("authorId", "createdAt");

-- AddForeignKey
ALTER TABLE "ModerationFlag" ADD CONSTRAINT "ModerationFlag_authorId_fkey" FOREIGN KEY ("authorId") REFERENCES "User"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "ModerationFlag" ADD CONSTRAINT "ModerationFlag_reviewedById_fkey" FOREIGN KEY ("reviewedById") REFERENCES "SuperAdmin"("id") ON DELETE SET NULL ON UPDATE CASCADE;

