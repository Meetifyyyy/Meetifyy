import { useNavigate } from 'react-router-dom';
import { HugeiconsIcon } from '@hugeicons/react';
import { LockKeyholeIcon } from '@hugeicons/core-free-icons';
import { Info } from '@shared/components/icons';
import { useAuth } from '@shared/context/AuthContext';
import DragSheet, { useDragSheet } from '@shared/components/DragSheet/DragSheet';
import { useVerificationModalStore } from '@shared/stores/verificationModalStore';
import styles from './VerificationModal.module.css';

export default function VerificationModal() {
  const { isOpen, closeVerificationModal } = useVerificationModalStore();

  if (!isOpen) return null;

  return (
    <DragSheet centered onClose={closeVerificationModal} className={styles.modal}>
      <VerificationBody />
    </DragSheet>
  );
}

function VerificationBody() {
  const { message, closeVerificationModal } = useVerificationModalStore();
  const { currentUser } = useAuth();
  const navigate = useNavigate();
  const { close } = useDragSheet();

  const isPending = currentUser?.verificationStatus === 'PENDING';

  const handleVerifyClick = () => {
    closeVerificationModal();
    navigate('/settings/verification');
  };

  return (
    <>
      <button
        type="button"
        onClick={() => close()}
        className={styles.closeButton}
        aria-label="Close modal"
      >
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5">
          <line x1="18" y1="6" x2="6" y2="18" />
          <line x1="6" y1="6" x2="18" y2="18" />
        </svg>
      </button>

      <div className={styles.iconCircle}>
        <HugeiconsIcon icon={LockKeyholeIcon} size={28} />
      </div>

      <h2 className={styles.title}>
        Account Verification Required
      </h2>

      <p className={styles.message}>
        {message || 'A quick live selfie confirms you are a real person. It is needed to message people, post, and create communities or activities.'}
      </p>

      {isPending && (
        <div className={styles.pendingBanner}>
          <Info size={20} className={styles.pendingIcon} />
          <div>
            <div className={styles.pendingHeading}>Verification Under Review</div>
            <div className={styles.pendingDesc}>
              Your live selfie is being reviewed by our moderators.
            </div>
          </div>
        </div>
      )}

      <div className={styles.actions}>
        <button
          type="button"
          onClick={handleVerifyClick}
          className={styles.primaryBtn}
        >
          {isPending ? 'Check Verification Status' : 'Verify with live selfie'}
        </button>
        <button
          type="button"
          onClick={() => close()}
          className={styles.secondaryBtn}
        >
          Maybe Later
        </button>
      </div>
    </>
  );
}
