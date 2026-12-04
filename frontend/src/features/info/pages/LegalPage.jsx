import PropTypes from 'prop-types';
import LegalDocumentPage from './LegalDocumentPage';
import styles from './StaticDocLayout.module.css';
import { useCookieConsent } from '@shared/context/CookieConsentContext';

const PAGES = {
  PRIVACY_POLICY: { badge: 'Legal & Transparency', fallbackTitle: 'Privacy Policy' },
  TERMS_OF_SERVICE: { badge: 'Terms of Service', fallbackTitle: 'Terms of Service' },
  COMMUNITY_GUIDELINES: { badge: 'Safety & Culture', fallbackTitle: 'Community Guidelines' },
  COOKIE_POLICY: { badge: 'Privacy & Security', fallbackTitle: 'Cookie Policy' },
};

/**
 * All four legal pages. One component, so moving between them keeps the header
 * and footer on screen and changes only the document.
 */
export default function LegalPage({ documentType }) {
  return (
    <LegalDocumentPage documentType={documentType} {...PAGES[documentType]}>
      {documentType === 'COOKIE_POLICY' && <StoragePreferences />}
    </LegalDocumentPage>
  );
}

LegalPage.propTypes = { documentType: PropTypes.oneOf(Object.keys(PAGES)).isRequired };

/**
 * The one control on a legal page. It is app behaviour, not document text, so
 * an admin editing the policy can neither add nor remove it.
 */
function StoragePreferences() {
  const { openPreferences } = useCookieConsent();
  return (
    <div className={`${styles.docHtml} ${styles.docExtra}`}>
      <h2>Your storage preferences</h2>
      <p>
        Every storage category Meetifyy uses is summarised in the panel below,
        in the same detail as this page describes.
      </p>
      <button
        type="button"
        onClick={openPreferences}
        className={styles.docButton}
        aria-label="Open storage preferences detail"
      >
        View Storage Details
      </button>
    </div>
  );
}
