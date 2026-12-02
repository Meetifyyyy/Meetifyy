/**
 * Text the server's moderation refused (HTTP 422, `code: 'content_blocked'`).
 *
 * Only in enforce mode, and only for the narrow cases the server blocks
 * outright (sexual content involving minors, explicit material). Every screen
 * that saves user text (post, comment, confession, community, campus event,
 * profile) says the same thing, and keeps what the person wrote so they can
 * change it: unlike a network failure, sending the same text again is refused
 * again, so the sentence asks for an edit rather than a retry.
 *
 * The sentence is the app's own, not the server's `message`, so it reads the
 * same everywhere and still says something sensible if the server's wording
 * changes. It stays up longer than an ordinary error toast because it is the
 * only explanation the person gets.
 */
import { showToast } from '../utils/toast';

export const CONTENT_BLOCKED_CODE = 'content_blocked';

export const CONTENT_BLOCKED_MESSAGE =
  "This goes against Meetifyy's community guidelines, so it can't be shared. Edit it and try again.";

/** Toast options for the refusal (see the note above on why it stays longer). */
export const CONTENT_BLOCKED_TOAST = { duration: 6000 };

export function isContentBlocked(err) {
  return err?.code === CONTENT_BLOCKED_CODE;
}

/**
 * An error toast for a failed save: the refusal stays up longer, and every
 * other error is shown exactly as `showToast(message, 'error')` would.
 */
export function showErrorToast(message, err) {
  if (isContentBlocked(err)) showToast(message, 'error', CONTENT_BLOCKED_TOAST);
  else showToast(message, 'error');
}
