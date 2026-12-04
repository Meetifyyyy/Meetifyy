import { IS_MOBILE_BUILD } from '@config';
import { preloadableLazy } from '@shared/utils/preloadableLazy';

/**
 * The website's public information pages, shared by the router and by the
 * links that lead to them, so a page is loaded before it is opened.
 *
 * The legal pages and Help & Support are website-only: the app opens them in
 * the system browser, so they are not bundled into it.
 */
export const LegalPage = IS_MOBILE_BUILD ? null : preloadableLazy(() => import('./pages/LegalPage'));
export const HelpSupportPage = IS_MOBILE_BUILD ? null : preloadableLazy(() => import('./help/HelpSupportPage'));
export const AboutPage = preloadableLazy(() => import('./pages/AboutPage'));

const DOCUMENTS = {
  '/privacy-policy': 'PRIVACY_POLICY',
  '/terms-and-conditions': 'TERMS_OF_SERVICE',
  '/community-guidelines': 'COMMUNITY_GUIDELINES',
  '/cookie-policy': 'COOKIE_POLICY',
};

/** Loads what `path` needs. A failure is retried when the page is opened. */
export function warmInfoPage(path) {
  const type = DOCUMENTS[path];
  if (type && LegalPage) {
    LegalPage.preload().catch(() => {});
    import('./pages/legalData').then((m) => m.warmLegalDocument(type)).catch(() => {});
  } else if (path === '/about') AboutPage.preload().catch(() => {});
  else if (path === '/help-and-support') HelpSupportPage?.preload().catch(() => {});
}
