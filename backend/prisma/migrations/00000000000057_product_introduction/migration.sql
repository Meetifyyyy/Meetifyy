-- The product introduction: the newest version an account finished, and the
-- slide an unfinished one reopens on. Every existing account starts at 0, so
-- everyone sees it once. Additive with constant defaults: no table rewrite, and
-- the previous release ignores both columns.
ALTER TABLE "User"
  ADD COLUMN "introVersion" INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN "introStep" INTEGER NOT NULL DEFAULT 0;
