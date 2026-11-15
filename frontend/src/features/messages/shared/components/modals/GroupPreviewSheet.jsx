import { useEffect, useRef } from 'react';
import DragSheet, { useDragSheet } from '@shared/components/DragSheet/DragSheet';
import GroupPreview from '../GroupPreview';
import frame from '@shared/components/modals/ConfirmModal.module.css';
import styles from './GroupPreviewSheet.module.css';

/**
 * The group preview in the app's dialog frame (DragSheet, sized like
 * ConfirmModal): a bottom sheet with a handle on phones, dragged down or
 * backed out of to close, and a centred dialog on larger screens. Opened by a
 * chat's invite card ("View group") and by an invite link.
 */
export default function GroupPreviewSheet({ groupId, code, messageId, snapshot, onClose }) {
  return (
    <DragSheet
      onClose={onClose}
      className={`${frame.confirmModal} ${styles.sheet}`}
      role="dialog"
      aria-modal="true"
      aria-label="Group invite"
      tabIndex={-1}
    >
      <PreviewBody groupId={groupId} code={code} messageId={messageId} snapshot={snapshot} />
    </DragSheet>
  );
}

function PreviewBody({ groupId, code, messageId, snapshot }) {
  const sheet = useDragSheet();
  const anchorRef = useRef(null);

  // Keyboard and screen-reader users start inside the dialog.
  useEffect(() => {
    anchorRef.current?.closest('[role="dialog"]')?.focus({ preventScroll: true });
  }, []);

  return (
    <div ref={anchorRef}>
      <GroupPreview
        groupId={groupId}
        code={code}
        messageId={messageId}
        snapshot={snapshot}
        onClose={() => sheet.close()}
      />
    </div>
  );
}
