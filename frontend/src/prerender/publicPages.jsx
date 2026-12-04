import { renderToString } from 'react-dom/server';
import { StaticRouter } from 'react-router-dom';
import { CookieConsentProvider } from '@shared/context/CookieConsentContext';
import LandingPage from '../features/auth/pages/LandingPage';
import LegalPage from '../features/info/pages/LegalPage';

/**
 * The public pages the build writes into their own HTML, and the module each
 * one's styles come from. Run by scripts/prerender-pages.mjs, never shipped.
 */
export const PAGES = {
  '/': { element: <LandingPage />, module: 'src/features/auth/pages/LandingPage.jsx', background: '#faf5ea', font: '/fonts/bricolage-latin.woff2' },
  '/privacy-policy': legal('PRIVACY_POLICY'),
  '/terms-and-conditions': legal('TERMS_OF_SERVICE'),
  '/community-guidelines': legal('COMMUNITY_GUIDELINES'),
  '/cookie-policy': legal('COOKIE_POLICY'),
};

function legal(documentType) {
  return {
    element: <LegalPage documentType={documentType} />,
    module: 'src/features/info/pages/LegalPage.jsx',
    background: '#ffffff',
  };
}

export function renderPage(path) {
  return renderToString(
    <StaticRouter location={path}>
      <CookieConsentProvider>{PAGES[path].element}</CookieConsentProvider>
    </StaticRouter>,
  );
}
