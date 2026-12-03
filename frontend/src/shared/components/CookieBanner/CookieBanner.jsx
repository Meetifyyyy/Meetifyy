import { useEffect, useRef } from 'react';
import { createPortal } from 'react-dom';
import { Link } from 'react-router-dom';
import { X, Lock, Shield, RefreshCw, Cookie, Info } from '@shared/components/icons';
import { useCookieConsent } from '@shared/context/CookieConsentContext';
import { IS_MOBILE_BUILD } from '@config';
import { useScrollLock } from '@shared/hooks/useScrollLock';
import { useOverlayBack } from '@shared/hooks/useOverlayBack';
import styles from './CookieBanner.module.css';

/* ─────────────────────────────────────────────────────────────
   Storage categories - user-focused plain language
   No em dashes used anywhere in this file
   ───────────────────────────────────────────────────────────── */
// Same wording and order as the app (storage_privacy_sheet.dart).
const CATEGORIES = [
  { id: 'auth', icon: Lock, name: 'Sign-in & security', description: 'Keeps you signed in and protects your account.' },
  { id: 'functional', icon: Shield, name: 'Preferences', description: 'Remembers your settings.' },
  {
    id: 'performance',
    icon: RefreshCw,
    name: 'Offline & speed',
    description: `Keeps recent content so ${IS_MOBILE_BUILD ? 'the app' : 'Meetifyy'} loads faster.`,
  },
  {
    id: 'errors',
    icon: Info,
    name: 'Error reports',
    description:
      'If something breaks, we get an anonymised report tagged with an internal account id. No messages, no screen recording.',
  },
];

/* ─────────────────────────────────────────────────────────────
   Storage Preferences Modal
   ───────────────────────────────────────────────────────────── */
export function CookiePreferencesModal() {
  const { preferencesOpen, closePreferences } = useCookieConsent();
  const closeRef = useRef(null);

  // Focus close button on open
  useEffect(() => {
    if (preferencesOpen) {
      setTimeout(() => closeRef.current?.focus(), 50);
    }
  }, [preferencesOpen]);

  // Back button and Escape dismiss the overlay
  useOverlayBack(preferencesOpen, closePreferences);
  useScrollLock(preferencesOpen);

  useEffect(() => {
    if (!preferencesOpen) return;
    const onKey = (e) => { if (e.key === 'Escape') closePreferences(); };
    document.addEventListener('keydown', onKey);
    return () => document.removeEventListener('keydown', onKey);
  }, [preferencesOpen, closePreferences]);

  if (!preferencesOpen) return null;

  return createPortal(
    <div
      className={styles.overlay}
      role="dialog"
      aria-modal="true"
      aria-label="How Meetifyy Uses Storage"
      onClick={(e) => { if (e.target === e.currentTarget) closePreferences(); }}
    >
      <div className={styles.modal} onClick={(e) => e.stopPropagation()}>
        {/* Header */}
        <div className={styles.modalHeader}>
          <div className={styles.headerLeft}>
            <div className={styles.headerTextGroup}>
              <h2 className={styles.modalTitle}>How Meetifyy Uses Storage</h2>
              <p className={styles.modalSubtitle}>Essential storage only. No advertising tracking{IS_MOBILE_BUILD ? '.' : ', and our analytics are cookieless.'}</p>
            </div>
          </div>
          <button
            ref={closeRef}
            type="button"
            className={styles.closeBtn}
            onClick={closePreferences}
            title="Close"
            aria-label="Close storage information"
          >
            <X size={15} />
          </button>
        </div>

        {/* Body */}
        <div className={styles.modalBody}>
          <div className={styles.categoryList} role="list">
            {CATEGORIES.map(({ id, icon: Icon, name, description }) => (
              <div key={id} className={styles.categoryItem} role="listitem">
                <Icon size={18} className={styles.catIcon} aria-hidden="true" />
                <div>
                  <span className={styles.catName}>{name}</span>
                  <p className={styles.catDesc}>{description}</p>
                </div>
              </div>
            ))}
          </div>
        </div>

        {/* Footer */}
        <div className={styles.modalFooter}>
          <div className={styles.footerLinks}>
            <Link to="/privacy-policy" onClick={closePreferences}>Privacy Policy</Link>
            {/* The app sets no cookies, so it has no cookie policy to point at. */}
            {!IS_MOBILE_BUILD && (
              <>
                <span className={styles.footerDot} aria-hidden="true">·</span>
                <Link to="/cookie-policy" onClick={closePreferences}>Cookie Policy</Link>
              </>
            )}
          </div>
          <button type="button" className={styles.gotItBtn} onClick={closePreferences}>
            Got it
          </button>
        </div>
      </div>
    </div>,
    document.body,
  );
}

/* ─────────────────────────────────────────────────────────────
   Compact Cookie & Storage Notice Banner
   Floating bottom-left card on desktop, bottom-docked on mobile
   ───────────────────────────────────────────────────────────── */
export default function CookieBanner() {
  const { hasAcknowledged, acknowledge, openPreferences } = useCookieConsent();

  // The installed app has no cookie banner. It is a notice for a website: it
  // sets no analytics (Vercel Analytics is not in the app bundle), keeps its
  // sign-in in the Keystore rather than a cookie, and everything it stores on
  // the device is strictly necessary. The same information stays reachable from
  // Settings > Storage & Privacy. A compile-time constant, so this branch is
  // folded away in the website bundle and the banner's markup is unreachable in
  // the app's.
  if (IS_MOBILE_BUILD || hasAcknowledged) return null;

  return (
    <div className={styles.bannerBackdrop} role="region" aria-label="Privacy notice">
      <div className={styles.banner}>
        <div className={styles.bannerHeader}>
          <div className={styles.bannerTitleGroup}>
            <div className={styles.bannerIconWrap} aria-hidden="true">
              <Cookie size={16} />
            </div>
            <h3 className={styles.bannerTitle}>Your privacy matters</h3>
          </div>
          <button
            type="button"
            className={styles.bannerCloseBtn}
            onClick={acknowledge}
            title="Dismiss"
            aria-label="Dismiss privacy notice"
          >
            <X size={14} />
          </button>
        </div>

        <p className={styles.bannerDesc}>
          Meetifyy uses essential cookies and browser storage to keep you signed in and
          remember your preferences. We do not use advertising tracking, and our analytics
          are cookieless.{' '}
          <button
            type="button"
            className={styles.inlineLink}
            onClick={openPreferences}
          >
            Learn more
          </button>
        </p>

        <div className={styles.bannerActions}>
          <button
            type="button"
            className={styles.prefsBtn}
            onClick={openPreferences}
            aria-label="View storage preferences"
          >
            Preferences
          </button>
          <button
            type="button"
            className={styles.acceptBtn}
            onClick={acknowledge}
            aria-label="Acknowledge and dismiss notice"
          >
            Understood
          </button>
        </div>
      </div>
    </div>
  );
}
