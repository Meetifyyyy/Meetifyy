import { AlertTriangle, Info } from '@shared/components/icons';
import DragSheet, { useDragSheet } from '@shared/components/DragSheet/DragSheet';
import styles from './ConfirmModal.module.css';

export default function ConfirmModal({
  title,
  desc,
  description,
  visible = true,
  onCancel,
  onConfirm,
  cancelText = 'Cancel',
  cancelLabel,
  confirmText = 'Confirm',
  confirmLabel,
  isDestructive = false,
  icon = null,
  // Phones: a centred dialog instead of a bottom sheet (no drag, no handle).
  centered = false,
}) {
  const actualDesc = desc || description;
  const actualConfirmText = confirmLabel || confirmText;
  const actualCancelText = cancelLabel || cancelText;

  return (
    <DragSheet
      open={visible}
      onClose={onCancel}
      centered={centered}
      className={styles.confirmModal}
      overlayClassName={centered ? styles.centeredOverlay : ''}
    >
      <ConfirmBody
        title={title}
        desc={actualDesc}
        cancelText={actualCancelText}
        confirmText={actualConfirmText}
        isDestructive={isDestructive}
        icon={icon}
        onCancel={onCancel}
        onConfirm={onConfirm}
      />
    </DragSheet>
  );
}

function ConfirmBody({ title, desc, cancelText, confirmText, isDestructive, icon, onCancel, onConfirm }) {
  const sheet = useDragSheet();
  const handleClose = () => sheet.close(onCancel);
  const handleConfirm = () => sheet.close(onConfirm);

  return (
    <>
    <div className={`${styles.confirmIcon} ${isDestructive ? styles.confirmIconDestructive : styles.confirmIconPrimary}`}>
      {icon || (isDestructive ? (
        <AlertTriangle size={24} strokeWidth={2} />
      ) : (
        <Info size={24} strokeWidth={2} />
      ))}
    </div>
    <div className={styles.confirmTitle}>{title}</div>
    {desc && <div className={styles.confirmDesc}>{desc}</div>}
    <div className={styles.confirmActions}>
      <button className={`${styles.confirmBtn} ${styles.confirmBtnCancel}`} onClick={handleClose}>{cancelText}</button>
      <button className={`${styles.confirmBtn} ${isDestructive ? styles.confirmBtnLeave : styles.confirmBtnPrimary}`} onClick={handleConfirm}>{confirmText}</button>
    </div>
    </>
  );
}
