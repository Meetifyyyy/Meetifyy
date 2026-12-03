/**
 * What happens to anything a person deletes, the same for every kind of
 * content (CLAUDE.md, "Deleted content"):
 *
 *   1. Deleting hides it at once. The delete path never erases the text.
 *   2. ContentRetentionService erases the text after ERASE_AFTER_DAYS.
 *   3. If it was reported, flagged or acted on by a moderator, the text is kept
 *      for HELD_ERASE_AFTER_DAYS, as the IT Rules 2021 require of content the
 *      platform takes down.
 */
export const ERASE_AFTER_DAYS = 30;
export const HELD_ERASE_AFTER_DAYS = 180;

const DAY_MS = 24 * 60 * 60 * 1000;

/** Content removed before this is erased, unless it is held. */
export function eraseCutoff(now: Date): Date {
  return new Date(now.getTime() - ERASE_AFTER_DAYS * DAY_MS);
}

/** Content removed before this is erased whatever happened to it. */
export function heldEraseCutoff(now: Date): Date {
  return new Date(now.getTime() - HELD_ERASE_AFTER_DAYS * DAY_MS);
}
