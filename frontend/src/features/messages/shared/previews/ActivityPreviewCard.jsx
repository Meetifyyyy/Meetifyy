import CalendarIcon from '@shared/components/ui/CalendarIcon';
import PreviewImage from './PreviewImage';
import { MapPin } from '@shared/components/icons';
import styles from './SharedActivityPreview.module.css';

/** Shared presentation for a chat attachment and the public product preview.
 * Session/cache/media resolution belongs to the caller, not this view. */
// The card already shows the date; older app messages sent the whole label
// ("Dec 10 • 5:00 PM – 6:00 PM") as the time, so a leading date is dropped
// here (same rule as the app's activity_time.dart).
const LEADING_DATE = /^\s*(?:[A-Za-z]{3},\s*)?[A-Za-z]{3,9}\s+\d{1,2}(?:,\s*\d{4})?\s*[•·]\s*/;
const DATE_ONLY = /^(?:(?:[A-Za-z]{3},\s*)?[A-Za-z]{3,9}\s+\d{1,2}(?:,\s*\d{4})?|Date(?: & Time)? TBD)$/;
export function activityTimeOnly(raw) {
  const stripped = String(raw || '').replace(LEADING_DATE, '').trim();
  return DATE_ONLY.test(stripped) ? '' : stripped;
}

export default function ActivityPreviewCard({ activity, coverSrc, fallbackCover, isMe = false, onClick, className = '' }) {
  const activityDate = new Date(activity.startDate || activity.date || Date.now());
  return (
    <div className={`${styles.activityShareCardNew} ${isMe ? styles.activityShareCardMe : styles.activityShareCardThem} ${className}`} onClick={onClick}>
      <div className={styles.activityShareCoverWrapper}>
        <PreviewImage src={coverSrc} fallbackSrc={fallbackCover || undefined} loading="lazy" className={styles.activityShareCover} alt={`${activity.title || 'Activity'} cover`} />
      </div>
      <div className={styles.activityShareContentNew}>
        <CalendarIcon date={activity.startDate || activity.date} dateLabel={activity.dateLabel} style={{ border: 'none' }} />
        <div className={styles.activityShareInfoNew}>
          <div className={styles.activityShareTitleNew}><span>{activity.title || 'Activity'}</span></div>
          <div className={styles.activityShareMetaRowNew}>
            {activity.dateLabel || (isNaN(activityDate.getTime()) ? '' : activityDate.toLocaleDateString('en-US', { month: 'short', day: 'numeric' }))} • {activityTimeOnly(activity.time) || 'TBD'}
          </div>
          {activity.location && <div className={styles.activityShareLocationNew}><MapPin size={13} className={styles.locIcon} /><span className={styles.locText}>{activity.location}</span></div>}
        </div>
      </div>
    </div>
  );
}
