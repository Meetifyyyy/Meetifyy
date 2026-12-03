import { StrictMode } from 'react';
import { clearExpiredStaleChunkMarker } from '@shared/lib/staleChunkRecovery';
import { scheduleStorageMaintenance } from '@shared/lib/storageMaintenance';
import { installNetworkStatus } from '@shared/lib/networkStatus';
import { bindOutbox } from './features/messages/shared/utils/outboxClient';
import { dropDeletedContent } from '@shared/lib/dropDeletedContent';
import { mutationDefaults } from '@shared/lib/mutationDefaults';
import { createRoot } from 'react-dom/client';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { AuthProvider } from './shared/context/AuthContext';
import { CookieConsentProvider } from './shared/context/CookieConsentContext';
import { Toaster } from 'sonner';
import { ThemeProvider } from './shared/context/ThemeContext';
import App from './App.jsx';
import { MediaViewerProvider } from './shared/context/MediaViewerContext';
import { UsersMapProvider } from './shared/hooks/useUsersMap';
import MediaViewerHost from './shared/components/MediaViewer/MediaViewerHost';
import { config } from '@config';
import { isNonProductionHost } from './config/deploymentEnv';
import { Analytics } from '@vercel/analytics/react';
import { SpeedInsights } from '@vercel/speed-insights/react';
import './styles/variables.css';
import './styles/global.css';
import './styles/typography.css';
import { bootWebSentry } from './platform/web/sentryBoot';

// Error monitoring first, so a failure during boot is held and reported once
// the SDK (a lazy chunk) arrives. A no-op without a DSN; see
// platform/web/sentryBoot.js and docs/OBSERVABILITY.md. The release is stamped at
// build time by vite.config.js.
bootWebSentry({
  config,
  isNonProductionHost: isNonProductionHost(window.location.hostname),
  release: typeof __MEETIFYY_SENTRY_RELEASE__ === 'string' ? __MEETIFYY_SENTRY_RELEASE__ : '',
});

// TanStack starts out believing it is online; make it follow the device (see
// the module) so queries pause and resume with the same signal the UI uses.
installNetworkStatus();

const queryClient = new QueryClient({
  defaultOptions: {
    // Fail fast offline instead of pausing silently; see the module.
    mutations: mutationDefaults,
    queries: {
      // 5 min: switching screens or returning to the app reuses the cache instead
      // of refetching every page. Live data arrives over sockets, and queries
      // that must be current set their own staleTime / refetchOnMount.
      staleTime: 5 * 60_000,
      gcTime:    1000 * 60 * 30,       // cached for 30 min
      refetchOnWindowFocus: true,     // Refetch when switching back to tab
      refetchOnReconnect: true,
      // Retry transient failures only.
      //
      // A flat `retry: 1` retried 4xx too, which is never useful — the server
      // has already given its answer — and is actively harmful on a 429: the
      // retry spends another point against the budget that just refused, so
      // being rate limited cost two requests instead of one. 401 has its own
      // refresh-and-retry path inside apiClient and must not be retried here
      // either.
      retry: (failureCount, error) => {
        const status = error?.status;
        if (typeof status === 'number' && status >= 400 && status < 500) {
          return false;
        }
        return failureCount < 1;
      },
      // Exponential backoff with jitter. Without the random component, every
      // client that failed at the same moment — a deploy, a blip, a burst of
      // 429s — retries at the same moment too, and the recovering server is hit
      // by a synchronised wave.
      retryDelay: (attempt) =>
        Math.min(30_000, 1000 * 2 ** attempt) * (0.5 + Math.random() * 0.5),
      // NOTE: `placeholderData: (prev) => prev` is deliberately NOT a global
      // default. As a default it applies when the *query key changes*, which
      // means every keyed query renders the previous key's data as though it
      // belonged to the new key — /profile/alice → /profile/bob showed alice's
      // avatar, bio and follower counts under bob's name until his fetch
      // landed. That is not staleness, it is the wrong record.
      //
      // It is the right behaviour for a query whose key varies over the *same*
      // dataset — a search term, a filter, a page — so those opt in
      // individually (useCrewDirectory, useGlobalSearch, useActivities).
    },
  },
});
dropDeletedContent(queryClient);

// The outbox updates a bubble through this cache. Bound here, not on the first
// socket connect, so a message delivered over REST while the socket is down
// still finishes its bubble (see features/messages/shared/utils/outboxClient.js).
bindOutbox(queryClient);

// Enable CSS :active pseudo-class on mobile Safari / iOS touch devices
if (typeof document !== 'undefined') {
  document.addEventListener('touchstart', () => {}, { passive: true });
}

// Disable browser context menu on images and videos globally
if (typeof window !== 'undefined') {
  window.addEventListener('contextmenu', (e) => {
    const target = e.target;
    if (target && (
      target.tagName === 'IMG' ||
      target.tagName === 'VIDEO' ||
      target.closest('img') ||
      target.closest('video')
    )) {
      e.preventDefault();
    }
  }, true);
}

/**
 * Vercel Web Analytics and Speed Insights.
 *
 * The `/react` entry points, not the `/next` ones the dashboard's snippet
 * shows — this is a Vite SPA, and the Next build of these packages expects a
 * router that does not exist here.
 *
 * Gated to production hosts on purpose. Both packages report to the project
 * they are deployed under, so leaving them on for the dev deployment would mix
 * the team's own click-throughs on dev.meetifyy.app into the numbers the
 * product is judged by, and inflate Speed Insights with a host that is behind
 * an auth gate. `isNonProductionHost` is the same check the service worker
 * uses, so "which deployment is this" has one answer in this file.
 *
 * Both are cookieless: no identifier is stored on the device and no profile
 * follows a visitor between sites. That is what makes them compatible with a
 * banner that only acknowledges storage rather than gathering per-category
 * consent — but see the Privacy Policy, which had to stop claiming the site
 * runs no analytics at all.
 */
function VercelInsights() {
  if (typeof window === 'undefined') return null;
  if (isNonProductionHost(window.location.hostname)) return null;
  return (
    <>
      <Analytics />
      <SpeedInsights />
    </>
  );
}

// Service Worker registration
//
// Two independent gates decide whether a real worker may run: the build-time
// flag (an explicit VITE_APP_ENV=production) and the hostname. Either one
// refusing is enough. A caching worker on a Cloudflare Access-protected host
// serves its cached shell without a network request for Access to authorize, so
// this failing open is an access-control hole rather than a caching nuisance.
if ('serviceWorker' in navigator) {
  const workerAllowed =
    config.features.enableServiceWorker &&
    !isNonProductionHost(window.location.hostname);

  if (!workerAllowed) {
    // Tear down any existing installation AND drop its caches. Unregistering
    // alone leaves the cached app shell on disk, and on the dev deployment that
    // shell is what let installed PWAs keep loading the site without ever making
    // a network request for Cloudflare Access to check.
    //
    // This runs immediately, unlike the tombstone worker the non-production
    // build ships, which only unregisters once every client has closed — and an
    // installed PWA that is never fully closed would otherwise stay stale
    // indefinitely.
    navigator.serviceWorker.getRegistrations().then(async (regs) => {
      await Promise.all(regs.map((r) => r.unregister()));
      if ('caches' in window) {
        const names = await caches.keys();
        await Promise.all(names.map((n) => caches.delete(n)));
      }
    }).catch(() => {});
  } else {
    window.addEventListener('load', () => {
      navigator.serviceWorker
        // `updateViaCache: 'none'` matters: it stops the browser answering the
        // /sw.js request from its HTTP cache, so a new worker is actually
        // discovered. Nothing is promoted here — see the note below.
        .register('/sw.js', { scope: '/', updateViaCache: 'none' })
        .catch((err) => console.warn('[SW] Registration failed:', err));
    });
  }
}

/**
 * Registration only. The worker is never promoted from here.
 *
 * There used to be a promotion path: a waiting worker was activated once the
 * tab had been hidden for a minute, and the page then reloaded itself. It
 * existed because `sw.js` deliberately does not call `skipWaiting()` — a new
 * worker activating under a running page lets Workbox delete the precache that
 * page is still loading lazy chunks from — which meant an installed PWA that is
 * never fully closed could sit on an old build for days.
 *
 * The launch-time version gate in index.html now covers that, and covers it
 * better: it checks the deployed version on every load, reopen and cold start,
 * and clears the caches before the app renders rather than reloading a page the
 * user had already been given.
 *
 * The promotion is gone because it broke the rule this feature is built on —
 * an already-open session must be left completely alone. Reloading a hidden tab
 * is still a reload the user did not ask for, and it discarded anything unsaved
 * in the page. Updates now happen at exactly one checkpoint: the loading screen.
 *
 * `registration.update()` polling is gone for the same reason. Nothing looks
 * for a new build mid-session, so nothing can act on finding one.
 */
createRoot(document.getElementById('root')).render(
  <QueryClientProvider client={queryClient}>
    <StrictMode>
      <ThemeProvider>
        <CookieConsentProvider>
          <AuthProvider>
            <MediaViewerProvider>
              <UsersMapProvider>
                <Toaster 
                  position="top-center" 
                  duration={4500} 
                  gap={10}
                  visibleToasts={4}
                  toastOptions={{
                    style: {
                      background: 'transparent',
                      border: 'none',
                      boxShadow: 'none',
                      padding: 0,
                      width: '380px',
                      maxWidth: 'calc(100vw - 24px)',
                    }
                  }}
                />
                <App />
                <MediaViewerHost />
                <VercelInsights />
              </UsersMapProvider>
            </MediaViewerProvider>
          </AuthProvider>
        </CookieConsentProvider>
      </ThemeProvider>
    </StrictMode>
  </QueryClientProvider>,
);




// Lazy routes have not necessarily loaded yet. Preserve a recent recovery
// marker so a repeatedly failing chunk cannot reload every new document.
clearExpiredStaleChunkMarker();

// Trim the on-device caches once per launch, when the browser is idle; see the
// module. After the render call so it can never delay the first paint.
scheduleStorageMaintenance();
