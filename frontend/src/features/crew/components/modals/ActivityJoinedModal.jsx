import styles from './ActivityJoinedModal.module.css';
import DragSheet, { useDragSheet } from '@shared/components/DragSheet/DragSheet';

export default function ActivityJoinedModal({ activity, isOpen, onClose }) {
  if (!isOpen || !activity) return null;

  return (
    <DragSheet centered onClose={onClose} className={styles.modal}>
      <JoinedBody onClose={onClose} />
    </DragSheet>
  );
}

function JoinedBody({ onClose }) {
  const { close } = useDragSheet();

  return (
    <>
      <div className={styles.iconWrapper}>
        <svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round">
          <path d="M21 11.5a8.38 8.38 0 0 1-.9 3.8 8.5 8.5 0 0 1-7.6 4.7 8.38 8.38 0 0 1-3.8-.9L3 21l1.9-5.7a8.38 8.38 0 0 1-.9-3.8 8.5 8.5 0 0 1 4.7-7.6 8.38 8.38 0 0 1 3.8-.9h.5a8.48 8.48 0 0 1 8 8v.5z"/>
        </svg>
      </div>

      <h3 className={styles.title}>Activity Joined!</h3>
      <p className={styles.subtitle}>
        You're all set! You have successfully joined the activity.
      </p>

      <div className={styles.actions}>
        <button className={`${styles.btnOkay} ${styles.primaryBtn}`} onClick={() => close(onClose)}>
          Okay
        </button>
      </div>
    </>
  );
}
