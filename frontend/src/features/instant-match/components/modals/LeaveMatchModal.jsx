import { useRef, useEffect, useCallback } from 'react';
import { useFocusTrap } from '../../hooks/useFocusTrap';
import '../../styles/instant-match.css';
import '../../styles/instant-match-chat.css';
import DragSheet, { useDragSheet } from '@shared/components/DragSheet/DragSheet';

/**
 * Confirmation before walking away from a match.
 *
 * "Find someone new" is destructive and irreversible — it ends the chat for
 * both people, permanently, with no way back to it. So it never fires on the
 * first tap. The wording names the other person and states both consequences
 * plainly rather than asking "are you sure?", which tells the user nothing
 * about what they are about to lose.
 */
export default function LeaveMatchModal({ partnerName, busy, onCancel, onConfirm }) {
  return (
    <DragSheet
      onClose={onCancel}
      dismissible={!busy}
      overlayClassName="im-scope"
      className="im-leave-card"
      role="alertdialog"
      aria-modal="true"
      aria-labelledby="im-leave-title"
    >
      <LeaveBody partnerName={partnerName} busy={busy} onCancel={onCancel} onConfirm={onConfirm} />
    </DragSheet>
  );
}

function LeaveBody({ partnerName, busy, onCancel, onConfirm }) {
  const { close } = useDragSheet();
  const cancel = useCallback(() => close(onCancel), [close, onCancel]);

  const ref = useRef(null);
  useFocusTrap(ref, true, busy ? undefined : cancel);

  // Cancel is the safe default, so it takes focus rather than the
  // destructive action — a stray Enter must not end someone's match.
  const cancelRef = useRef(null);
  useEffect(() => { cancelRef.current?.focus(); }, []);

  return (
    <div ref={ref}>
      <h2 id="im-leave-title" className="im-title im-leave-title">
        Leave this match?
      </h2>
      <p className="im-lede im-leave-body">
        You and <strong>{partnerName}</strong> will no longer be connected, and this
        Instant Match chat will end for both of you.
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
          className="im-btn im-btn-danger"
          onClick={onConfirm}
          disabled={busy}
        >
          {busy ? 'Leaving…' : 'Leave & find someone new'}
        </button>
      </div>
    </div>
  );
}
