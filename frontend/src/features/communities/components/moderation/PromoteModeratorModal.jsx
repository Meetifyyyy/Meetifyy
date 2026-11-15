import DragSheet, { useDragSheet } from '@shared/components/DragSheet/DragSheet';
import { useModeratorPermissions } from '@shared/hooks/useModeratorPermissions';
import { ShieldPlus } from '@shared/components/icons';
import ModeratorPermissionList from './ModeratorPermissionList';
import styles from './PromotionModals.module.css';

/**
 * The owner's confirmation before handing someone moderator powers.
 * Follows the standard application confirmation modal design.
 */
export default function PromoteModeratorModal({ memberName, isBusy, onConfirm, onCancel }) {
  // Back, Escape and the backdrop dismiss without promoting — same as Cancel.
  return (
    <DragSheet
      centered
      onClose={onCancel}
      className={styles.card}
      role="dialog"
      aria-modal="true"
      aria-labelledby="promote-mod-title"
    >
      <PromoteBody memberName={memberName} isBusy={isBusy} onConfirm={onConfirm} onCancel={onCancel} />
    </DragSheet>
  );
}

function PromoteBody({ memberName, isBusy, onConfirm, onCancel }) {
  const { permissions, isLoading, isError } = useModeratorPermissions();
  const { close } = useDragSheet();

  // The list is the entire point of this modal. Confirming while it failed to
  // load would mean approving a grant we could not describe.
  const canConfirm = !isBusy && !isLoading && !isError && permissions.length > 0;

  return (
    <>
      <div className={styles.badge} aria-hidden="true">
        <ShieldPlus size={24} strokeWidth={2} />
      </div>

      <h2 id="promote-mod-title" className={styles.title}>
        Make {memberName || 'this member'} a moderator?
      </h2>
      <p className={styles.lede}>They&apos;ll be able to:</p>

      <div className={styles.listWrap}>
        <ModeratorPermissionList
          permissions={permissions}
          isLoading={isLoading}
          isError={isError}
        />
      </div>

      <p className={styles.footnote}>
        You can remove moderator access at any time.
      </p>

      <div className={styles.actions}>
        <button type="button" className={styles.secondary} onClick={() => close(onCancel)} disabled={isBusy}>
          Cancel
        </button>
        <button type="button" className={styles.primary} onClick={onConfirm} disabled={!canConfirm}>
          {isBusy ? 'Making moderator…' : 'Make moderator'}
        </button>
      </div>
    </>
  );
}
