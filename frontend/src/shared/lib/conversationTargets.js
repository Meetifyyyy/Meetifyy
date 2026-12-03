/**
 * Whether a conversation can still be sent into.
 *
 * The chat list deliberately KEEPS a conversation whose other participant has
 * deleted their account — the history belongs to both people, and losing it
 * because the other person left would be the wrong outcome. It renders them as
 * "Deleted User" with the default avatar, which is right for the inbox.
 *
 * A picker is a different question. Share and invite modals are asking "where
 * do you want to send this", and the backend refuses a send to an unavailable
 * recipient with `RECIPIENT_UNAVAILABLE`. Offering that thread as a target
 * therefore presents a choice that can only end in an error — and, worse,
 * presents "Deleted User" as though it were somebody you could reach.
 *
 * So: visible in the inbox, absent from every picker. One predicate, used by
 * both, so the two cannot drift.
 */

/** True when this thread's counterpart no longer exists. */
export function isConversationUnavailable(conversation) {
  if (!conversation) return true;
  return Boolean(
    conversation.targetUserUnavailable || conversation.targetUser?.isDeleted
  );
}

/**
 * Threads that can be sent into.
 *
 * Groups are kept even when a member has deleted their account: the rest of
 * the group is still there to receive the message, and the backend only
 * refuses a one-to-one thread whose sole counterpart is gone.
 *
 * `canSendMessages === false` covers verification (and any other rule the
 * server applies on the send), because the server computes that flag from every
 * rule it will apply on the send — so a restricted thread cannot be offered as a share
 * target even if it somehow survived the server's own list filter. Checked
 * only when the field is present, for the reason spelled out on
 * `isUserUnavailable`: a narrow payload must not be able to empty a picker.
 */
export function sendableConversations(conversations) {
  return (conversations || []).filter(
    (c) =>
      !isConversationUnavailable(c) &&
      !(
        c &&
        Object.prototype.hasOwnProperty.call(c, 'canSendMessages') &&
        c.canSendMessages === false
      ),
  );
}

/**
 * True when a user row should never appear in a picker.
 *
 * Two independent reasons, and both are server-enforced already:
 *   - the account is gone, or its profile is not available to this viewer;
 *   - the account is not verified, so the send would be refused anyway.
 *
 * `verificationStatus` is only checked when the field is actually present.
 * Several selector payloads are deliberately narrow (`/api/users/connections`
 * returns six columns) and treating a missing field as "unverified" would empty
 * those lists completely. That is the correct bias for a SECOND line of
 * defence: the query is the thing that guarantees the rule, and this must not
 * be able to break a list on its own if a payload shape changes.
 */
export function isUserUnavailable(user) {
  if (!user) return true;
  if (user.isDeleted || user.profileAvailable === false) return true;
  if (
    Object.prototype.hasOwnProperty.call(user, 'verificationStatus') &&
    user.verificationStatus !== 'VERIFIED'
  ) {
    return true;
  }
  return false;
}

/**
 * True when this person does not accept `action` ('group' | 'activity') from
 * the viewer, as the server said in the list. Such a person
 * stays in the picker and cannot be picked.
 */
export function isClosedTo(user, action) {
  return Array.isArray(user?.closedTo) && user.closedTo.includes(action);
}

/** The server's code for an action someone's contact settings refuse. Its
 *  message is written to be shown. */
export const isContactRefused = (err) => (err?.code || err?.errorCode) === 'CONTACT_NOT_ACCEPTED';

/**
 * Users that can be picked.
 *
 * The server already excludes unavailable and unverified accounts from
 * `/api/users/connections`, so this is a second line rather than the
 * enforcement — it exists because these lists are cached (20s server-side, 30s
 * in React Query) and a response fetched a moment before a deletion or a
 * verification change would otherwise keep offering that person until both
 * caches turn over.
 *
 * It is NOT where the rule lives. If this filter is ever the only thing
 * removing an ineligible account from a list, the row still crossed the network
 * and the fix belongs in the query, not here.
 */
export function selectableUsers(users) {
  return (users || []).filter((u) => u && u.id && !isUserUnavailable(u));
}

/**
 * Whether a conversation row matches what the user typed into a picker.
 *
 * The server has already matched the term against the group's name or the DM
 * partner's display name / username, in the query, before the page limit — so
 * this is a second line, exactly like `sendableConversations` above, and it
 * must match on the SAME fields the server does. A client filter that only
 * looked at `conversation.name` (which is what every share modal did) dropped
 * the rows the server had returned for a username match, so searching by
 * handle found nothing even though the request had succeeded.
 *
 * An empty term matches everything, and a row is kept whenever the term is
 * present in any field the list can render it under.
 */
export function matchesRecipientSearch(conversation, term) {
  const needle = (term || '').trim().toLowerCase();
  if (!needle) return true;
  if (!conversation) return false;

  const haystacks = [
    conversation.name,
    conversation.targetUser?.displayName,
    conversation.targetUser?.username,
    conversation.otherUser?.displayName,
    conversation.otherUser?.username,
  ];

  return haystacks.some(
    (value) => typeof value === 'string' && value.toLowerCase().includes(needle),
  );
}
