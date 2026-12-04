import { useLayoutEffect } from 'react';
import { IS_MOBILE_BUILD } from '@config';
import { hasStaticPage, replaceStaticPage } from '@shared/lib/staticPage';
import { useSmartBack } from '@shared/hooks/useSmartBack';
import LandingNavbar from '../../auth/landing/components/LandingNavbar';
import LandingFooter from '../../auth/landing/components/LandingFooter';
import '../../auth/landing/landing.css';
import styles from './StaticDocLayout.module.css';
import { ChevronLeft } from '@shared/components/icons';

export default function StaticDocLayout({
  badge,
  title,
  subtitle,
  effectiveDate,
  // Shown for the four legal documents. Absent on pages without one (About).
  effectiveFrom,
  noHeroCard = false,
  leftAlign = false,
  // The four legal documents: a quiet document header and a reading column,
  // with `aside` (the "On this page" list) beside it on wide screens.
  legal = false,
  aside = null,
  children,
}) {
  /*
   * These pages used to pin `data-theme` to light with a MutationObserver,
   * the same way the landing page still does, so they rendered white in a dark
   * app. They have a designed dark palette now — see
   * StaticDocLayout.module.css — so the pin is gone and they follow the theme
   * like every other screen.
   *
   * The landing page keeps its pin deliberately. It is a marketing surface
   * with its own art direction and no dark treatment, and it is explicitly out
   * of scope.
   */

  /*
   * A LAYOUT effect, not a passive one.
   *
   * These lines hand the document's scrolling from the app shell (which pins
   * html/body/#root to the viewport and scrolls inside) to the page itself,
   * and hand it back on the way out. As a `useEffect` that swap ran AFTER the
   * browser had already painted, so every entry and every exit showed one frame
   * of the new page inside the old scroll container — the flicker when leaving a
   * legal page for Sign In and the one when pressing back onto it again.
   *
   * `useLayoutEffect` runs after the DOM is updated and before paint, so the
   * container is already correct in the first frame anyone sees. The work is a
   * handful of style writes on three elements, which is well within the budget
   * for blocking a frame.
   */
  useLayoutEffect(() => {
    if (!hasStaticPage()) window.scrollTo({ top: 0, behavior: 'instant' });

    const htmlEl = document.documentElement;
    const bodyEl = document.body;
    const rootEl = document.getElementById('root');

    // Plain white behind the page, not the app's blue gradient.
    htmlEl.classList.add('doc-surface');
    htmlEl.style.overflow = 'auto';
    bodyEl.style.height = 'auto';
    bodyEl.style.overflow = 'visible';
    if (rootEl) {
      rootEl.style.height = 'auto';
      rootEl.style.overflow = 'visible';
    }
    replaceStaticPage();

    return () => {
      htmlEl.classList.remove('doc-surface');
      // Cleared, not restored: a value captured while a scroll lock or another
      // page's override was applied would be written back and leave the app
      // unable to scroll until a reload.
      htmlEl.style.removeProperty('overflow');
      bodyEl.style.removeProperty('height');
      bodyEl.style.removeProperty('overflow');
      if (rootEl) {
        rootEl.style.removeProperty('height');
        rootEl.style.removeProperty('overflow');
      }
    };
  }, []);

  return (
    <div className={legal ? `${styles.pageWrapper} ${styles.legal}` : styles.pageWrapper}>
      {/* In the app this is a screen, not a website page: an app top bar that
          clears the status bar, and no marketing navbar or footer. */}
      {IS_MOBILE_BUILD ? <AppTopBar title={title} /> : <LandingNavbar />}
      <main className={styles.mainContent}>
        {legal ? (
          <header className={styles.legalHeader}>
            <h1 className={styles.legalTitle}>{title}</h1>
            {subtitle && <p className={styles.legalSubtitle}>{subtitle}</p>}
            {(effectiveDate || effectiveFrom) && (
              <p className={styles.legalMeta}>
                {effectiveFrom && <span>Effective {effectiveFrom}</span>}
                {effectiveDate && <span>Last updated {effectiveDate}</span>}
              </p>
            )}
          </header>
        ) : noHeroCard ? (
          <div className={leftAlign ? styles.heroNoCardLeft : styles.heroNoCard}>
            {badge && <div className={styles.badge}>{badge}</div>}
            <h1 className={`${leftAlign ? styles.titleNoCardLeft : styles.titleNoCard} landing-font-display`}>{title}</h1>
            {subtitle && <p className={leftAlign ? styles.subtitleLeft : styles.subtitle}>{subtitle}</p>}
            {(effectiveDate || effectiveFrom) && (
              <div className={leftAlign ? styles.metaRowLeft : styles.metaRow}>
                {effectiveDate && (
                  <span>Last Updated: <strong className={styles.effectiveBadge}>{effectiveDate}</strong></span>
                )}
                {effectiveFrom && <span>Effective: <strong className={styles.effectiveBadge}>{effectiveFrom}</strong></span>}
              </div>
            )}
          </div>
        ) : (
          <div className={styles.hero}>
            <div className={styles.heroGlow} />
            {badge && <div className={styles.badge}>{badge}</div>}
            <h1 className={`${styles.title} landing-font-display`}>{title}</h1>
            {subtitle && <p className={styles.subtitle}>{subtitle}</p>}
            {(effectiveDate || effectiveFrom) && (
              <div className={styles.metaRow}>
                {effectiveDate && (
                  <span>Last Updated: <strong className={styles.effectiveBadge}>{effectiveDate}</strong></span>
                )}
                {effectiveFrom && <span>Effective: <strong className={styles.effectiveBadge}>{effectiveFrom}</strong></span>}
              </div>
            )}
          </div>
        )}

        {legal ? (
          <div className={styles.legalGrid}>
            {aside}
            <div className={styles.legalBody}>{children}</div>
          </div>
        ) : (
          <div className={styles.bodyContainer}>{children}</div>
        )}
      </main>
      {!IS_MOBILE_BUILD && <LandingFooter />}
    </div>
  );
}

function AppTopBar({ title }) {
  const goBack = useSmartBack();
  return (
    <header className={styles.appTopBar}>
      <button
        type="button"
        className={styles.appBackBtn}
        aria-label="Go back"
        onClick={() => goBack('/settings')}
      >
        <ChevronLeft size={20} />
      </button>
      <span className={styles.appTopBarTitle}>{title}</span>
      <span className={styles.appBackBtn} aria-hidden="true" />
    </header>
  );
}
