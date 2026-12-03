/**
 * Why a message was not sent, in words the person can act on.
 *
 * The bubble used to say "Not delivered" whatever happened, so being removed
 * from a group, an expired sign-in and a dropped connection all looked alike,
 * and all offered the same retry. The server now says why it refused (a
 * socket ack's `errorCode`, a REST error's `code`), and a failure that never
 * reached the server is told apart by having no HTTP status at all.
 *
 * `retryable` is false for a refusal that a retry cannot change. Those keep
 * the message and its text in the bubble, but offer no "Try again".
 */
import { NOT_A_MEMBER } from './groupMembership';

const REASONS = {
  network: { reason: 'Check your connection and try again.', retryable: true },
  'rate-limited': { reason: 'You’ve sent too many messages. Try again shortly.', retryable: true },
  auth: { reason: 'Sign in again to send messages.', retryable: true },
  'not-member': { reason: 'You’re no longer in this group.', retryable: false },
  unavailable: { reason: 'This account is no longer available.', retryable: false },
  'not-accepting': { reason: "This person can't be added to groups.", retryable: false },
  verification: { reason: 'Verify your account to send messages.', retryable: false },
  refused: { reason: 'You can’t send messages here.', retryable: false },
  unknown: { reason: 'Something went wrong. Try again.', retryable: true },
};

const codeOf = (failure) => {
  if (!failure || typeof failure !== 'object') return '';
  const code = failure.errorCode || failure.code || failure.data?.code || '';
  return typeof code === 'string' ? code.toUpperCase() : '';
};

/** The reason key for an outbox failure (see outbox.js `onFailed`). */
export function sendFailureReason(failure) {
  const code = codeOf(failure);
  if (code === NOT_A_MEMBER) return 'not-member';
  if (code === 'RECIPIENT_UNAVAILABLE') return 'unavailable';
  if (code === 'CONTACT_NOT_ACCEPTED') return 'not-accepting';
  if (code === 'VERIFICATION_REQUIRED') return 'verification';
  if (code === 'RATE_LIMITED') return 'rate-limited';
  const status = typeof failure?.status === 'number' ? failure.status : undefined;
  if (status === 401) return 'auth';
  if (status === 429) return 'rate-limited';
  if (status === 403 || code === 'REJECTED') return 'refused';
  // Never reached the server: an Error with no status (fetch failed, timed out).
  if (failure instanceof Error && status === undefined) return 'network';
  return 'unknown';
}

/** Why, in words, and whether trying again can work, for a reason key. */
export function describeSendFailure(reason) {
  return REASONS[reason] || REASONS.unknown;
}
