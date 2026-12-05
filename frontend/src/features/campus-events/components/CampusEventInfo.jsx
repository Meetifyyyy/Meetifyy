import { formatDetailDateDisplay, formatDetailTimeDisplay } from '../utils/formatEvent';
import { Calendar3DIcon, Clock3DIcon, Venue3DIcon, Organizer3DIcon } from './Event3DIcons';
import styles from '../pages/CampusEventDetailPage.module.css';

/** When, where and by whom: the event page's info cards. */
export default function CampusEventInfo({ event }) {
  return (
    <div className={styles.infoSection}>
      {/* Date */}
      <div className={styles.infoCard}>
        <div className={styles.infoIconWrapper}>
          <Calendar3DIcon size={28} />
        </div>
        <div className={styles.infoBody}>
          <span className={styles.infoSubtitle}>Date</span>
          <span className={styles.infoValueLarge}>{formatDetailDateDisplay(event.startTime, event.endTime)}</span>
        </div>
      </div>

      {/* Time */}
      <div className={styles.infoCard}>
        <div className={styles.infoIconWrapper}>
          <Clock3DIcon size={28} />
        </div>
        <div className={styles.infoBody}>
          <span className={styles.infoSubtitle}>Time</span>
          <span className={styles.infoValueLarge}>{formatDetailTimeDisplay(event.startTime, event.endTime)}</span>
        </div>
      </div>

      {/* Venue */}
      {event.venue && (
        <div className={styles.infoCard}>
          <div className={styles.infoIconWrapper}>
            <Venue3DIcon size={28} />
          </div>
          <div className={styles.infoBody}>
            <span className={styles.infoSubtitle}>Venue</span>
            <span className={styles.infoValueLarge}>{event.venue}</span>
          </div>
        </div>
      )}

      {/* Organizer */}
      <div className={styles.infoCard}>
        <div className={styles.infoIconWrapper}>
          <Organizer3DIcon size={28} />
        </div>
        <div className={styles.infoBody}>
          <span className={styles.infoSubtitle}>Organizer</span>
          <span className={styles.infoValueLarge}>{event.hostedBy}</span>
        </div>
      </div>
    </div>
  );
}
