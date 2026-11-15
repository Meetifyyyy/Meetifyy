import { useEffect, useId, useRef, useState } from 'react';
import DragSheet, { useDragSheet } from '@shared/components/DragSheet/DragSheet';
import { CONFESSION_REACTIONS } from '@shared/lib/confessionReactions';
import RollingCount from './RollingCount';
import styles from './ReactionCountsModal.module.css';

/**
 * How a confession's reactions add up: every kind with its count, most first,
 * read left to right. Counts only, never who reacted.
 *
 * `state` is the confession's reaction state (reactionStateOf), so the numbers
 * follow the card live, the caller's own change included. The ORDER is taken
 * once, when the modal opens: a count changing while it is open (yours, or
 * someone else's arriving live) never moves a tile under the finger.
 *
 * Each tile is also a way to react: `onChoose(key)` with the tapped kind,
 * which the caller treats as the picker does (your own again takes it back).
 * Closing, by any route, plays the way out (DragSheet) before `onClose`. A
 * choice is applied as that ends, not when tapped: the card then changes in
 * view (an emoji easing out, the total rolling) rather than behind the fading
 * backdrop, where it would only ever be seen to have snapped.
 */
export default function ReactionCountsModal({ open, state, onClose, onChoose }) {
  const titleId = useId();
  const [order, setOrder] = useState(null);

  // Taken as it opens, dropped as it closes.
  if (open && !order) {
    setOrder([...CONFESSION_REACTIONS].sort((a, b) => state.reactions[b.key] - state.reactions[a.key]));
  } else if (!open && order) {
    setOrder(null);
  }

  return (
    <DragSheet
      open={Boolean(open && order)}
      onClose={onClose}
      className={styles.sheet}
      role="dialog"
      aria-modal="true"
      aria-labelledby={titleId}
    >
      {order && <ReactionBody titleId={titleId} order={order} state={state} onChoose={onChoose} onClose={onClose} />}
    </DragSheet>
  );
}

function ReactionBody({ titleId, order, state, onChoose, onClose }) {
  const sheet = useDragSheet();
  const closeRef = useRef(null);
  const [leaving, setLeaving] = useState(false);

  // Latest callbacks, so a live update re-rendering the parent while this
  // closes cannot swap them mid-exit.
  const done = useRef({ onClose, onChoose });
  useEffect(() => {
    done.current = { onClose, onChoose };
  });

  useEffect(() => {
    closeRef.current?.focus({ preventScroll: true });
  }, []);

  const leave = (key) => {
    setLeaving(true);
    sheet.close(() => {
      if (key) done.current.onChoose?.(key);
      done.current.onClose();
    });
  };

  const noun = state.reactionCount === 1 ? 'reaction' : 'reactions';

  return (
    <>
    <div className={styles.head}>
      <h2 id={titleId} className={styles.title}>Reactions</h2>
      <span className={styles.total}>
        <RollingCount value={state.reactionCount} /> {noun}
      </span>
      <button ref={closeRef} type="button" className={styles.close} onClick={() => leave()} aria-label="Close">
        <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" aria-hidden="true">
          <line x1="18" y1="6" x2="6" y2="18" />
          <line x1="6" y1="6" x2="18" y2="18" />
        </svg>
      </button>
    </div>
    <ol className={styles.row}>
      {order.map((r) => {
        const n = state.reactions[r.key];
        return (
          <li key={r.key} className={styles.cell}>
            <button
              type="button"
              className={styles.item}
              data-empty={n === 0 ? '' : undefined}
              aria-pressed={state.myReaction === r.key}
              aria-label={`${r.label}, ${n}. ${state.myReaction === r.key ? 'Remove your reaction' : 'React with this'}`}
              disabled={leaving}
              onClick={() => leave(r.key)}
            >
              <span className={styles.emoji} aria-hidden="true">{r.emoji}</span>
              <span className={styles.count} aria-hidden="true"><RollingCount value={n} /></span>
              <span className={styles.label} aria-hidden="true">{r.label}</span>
            </button>
          </li>
        );
      })}
    </ol>
    </>
  );
}
