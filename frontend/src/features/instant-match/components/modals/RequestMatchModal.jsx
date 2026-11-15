import { useRef, useEffect, useCallback } from 'react';
import { useFocusTrap } from '../../hooks/useFocusTrap';
import DragSheet, { useDragSheet } from '@shared/components/DragSheet/DragSheet';
import { getActivityVerb } from '../../constants/matchConstants';
import Face from '../art/Face';
import { MatchMark } from '../decor/Decor';
import '../../styles/instant-match.css';
import '../../styles/instant-match-chat.css';

/**
 * Confirmation before asking one person on the roster to match.
 *
 * A request interrupts a stranger's search with a card they have to answer,
 * so it never goes on the first tap. The dialog names them by handle, says
 * what they are up for, and says what happens to this user's own search.
 */
export default function RequestMatchModal({ person, busy, onCancel, onConfirm }) {
  return (
    <DragSheet
      onClose={onCancel}
      dismissible={!busy}
      overlayClassName="im-scope"
      className="im-leave-card im-request-card"
      role="alertdialog"
      aria-modal="true"
      aria-labelledby="im-request-title"
    >
      <RequestBody person={person} busy={busy} onCancel={onCancel} onConfirm={onConfirm} />
    </DragSheet>
  );
}

function RequestBody({ person, busy, onCancel, onConfirm }) {
  const { close } = useDragSheet();
  const cancel = useCallback(() => close(onCancel), [close, onCancel]);

  const ref = useRef(null);
  useFocusTrap(ref, true, busy ? undefined : cancel);

  const cancelRef = useRef(null);
  useEffect(() => { cancelRef.current?.focus(); }, []);

  const name = person.user.displayName || person.user.username || 'this student';
  const handle = person.user.username ? `@${person.user.username}` : name;

  return (
    <div ref={ref} className="im-request-body">
      <span className="im-request-face">
        <Face avatar={person.user.avatar} name={name} size={64} />
        <span className="im-request-mark" aria-hidden="true"><MatchMark /></span>
      </span>
      <h2 id="im-request-title" className="im-title im-leave-title">
        Send a match request to {handle}?
      </h2>
      <p className="im-lede im-leave-body">
        They want to {getActivityVerb(person.activity)}. If they accept, you&apos;re
        matched. If not, your search carries on.
      </p>

      <div className="im-leave-actions">
        <button
          type="button"
          className="im-btn im-btn-ghost"
          onClick={cancel}
          disabled={busy}
          ref={cancelRef}
        >
          Cancel
        </button>
        <button
          type="button"
          className="im-btn im-btn-primary"
          onClick={onConfirm}
          disabled={busy}
        >
          {busy ? 'Sending…' : 'Send request'}
        </button>
      </div>
    </div>
  );
}
