import { createPortal } from 'react-dom';
import styles from './IntroductionGate.module.css';

/** How long the cover takes to come up. */
export const COVER_MS = 300;

/** The introduction's own background, fading in over the screen that leads to it. */
export default function IntroductionCover() {
  return createPortal(<div className={`${styles.backdrop} ${styles.cover}`} aria-hidden="true" />, document.body);
}
