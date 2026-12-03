import { useState } from 'react';
import { AlertCircle } from '@shared/components/icons';
import ConfirmModal from '@shared/components/modals/ConfirmModal';
import { describeSendFailure } from '../utils/sendFailure';
import styles from './ChatMessageList.module.css';

const stop = (e) => e.stopPropagation();

/**
 * "Not sent" under a message that failed. Pressing it says why, and offers to
 * try again where that can work (`onRetry` is left out where it cannot).
 */
export default function FailedMessageStatus({ reason: key, onRetry }) {
  const [open, setOpen] = useState(false);
  const { reason, retryable } = describeSendFailure(key);
  const canRetry = retryable && Boolean(onRetry);
  const close = () => setOpen(false);

  return (
    // The box is a child of the bubble to React: without this, pressing it
    // would also swipe, hold or open the message underneath.
    <span className={styles.msgFailed} onClick={stop} onContextMenu={stop} onTouchStart={stop} onTouchMove={stop} onTouchEnd={stop}>
      <button type="button" className={styles.msgRetryButton} aria-haspopup="dialog" onClick={() => setOpen(true)}>
        <AlertCircle size={13} style={{ color: '#ef4444' }} aria-hidden="true" />
        <span>Not sent</span>
      </button>
      {open && (
        <ConfirmModal
          centered
          title="Not sent"
          desc={reason}
          cancelText={canRetry ? 'Cancel' : null}
          confirmText={canRetry ? 'Try again' : 'OK'}
          onCancel={close}
          onConfirm={() => {
            close();
            if (canRetry) onRetry();
          }}
        />
      )}
    </span>
  );
}
