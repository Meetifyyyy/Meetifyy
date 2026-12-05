import { lazy, Suspense, useEffect, useLayoutEffect, useMemo, useState } from 'react';
import { AboutPage, HelpSupportPage, LegalPage } from './features/info/infoRoutes';
import { dropStaticPage, hasStaticPage } from '@shared/lib/staticPage';
import OnlineOnlyPage from '@shared/components/OnlineOnlyPage';
import { AuthShell, LoginPage, SignupPage, preloadAuthScreens } from './features/auth/routes/authRoutes';
import SignOutOverlay from '@shared/components/SignOutOverlay/SignOutOverlay';
import { hasAffiliationField, isAffiliationActive } from '@shared/lib/campusAccess';
import { warmCampusHero } from './features/campus/lib/heroPreload';
import { IS_DEV_BUILD, IS_MOBILE_BUILD } from '@config';
import { isKnownAppRoute, normalisePathname } from '@config/seo';
import { createBrowserRouter, RouterProvider, Navigate, Outlet, ScrollRestoration, useLocation } from 'react-router-dom';
import { QueryErrorResetBoundary } from '@tanstack/react-query';
import { SmartBackTracker } from './shared/hooks/useSmartBack';
import { useKeyboardInset } from './shared/hooks/useKeyboardInset';
import { useAuth, AUTH_STATUS } from './shared/context/AuthContext';
import DashboardLayoutWrapper from './layout/DashboardLayoutWrapper';
import ErrorBoundary, { RouteErrorBoundary } from './shared/components/ErrorBoundary';
import PageMetadata from './shared/seo/PageMetadata';
import SocketManager from './shared/components/SocketManager';
import OfflineNotice from './shared/components/OfflineNotice';
import PushSync from './shared/push/PushSync';
import OverlayHistoryBridge from './shared/components/OverlayHistoryBridge';
import LegacyPathRedirect from './shared/components/LegacyPathRedirect';
import { setRedirectIntent, peekRedirectIntent, clearRedirectIntent } from './shared/utils/redirectIntent';
import { isSignupInProgress } from './features/auth/context/SignupContext';
import CookieBanner, { CookiePreferencesModal } from './shared/components/CookieBanner/CookieBanner';
// DEV PREVIEW — remove before shipping
import CriticalErrorScreen from './shared/components/ui/CriticalErrorScreen';
import useDevToolsStore from './shared/stores/devToolsStore';
// Dev-only, and now off by default: the lab's floating button is fixed above
// everything at the bottom-right, so leaving it always-on in dev meant it sat
// on top of real controls (the chat Send button among them). Enable it from
// Settings -> Developer.
function NotificationLabMount() {
  const enabled = useDevToolsStore((s) => s.notificationLabEnabled);
  if (!IS_DEV_BUILD || !NotificationPlayground || !enabled) return null;
  return (
    <Suspense fallback={null}>
      <NotificationPlayground />
    </Suspense>
  );
}

// These three previews live in src/local/, which is gitignored — they exist on a
// developer's machine and never in a clean checkout.
//
// The gate MUST be the inline `import.meta.env.DEV`, not the IS_DEV_BUILD
// re-export. Vite substitutes the inline form with the literal `false` in a
// production build, so Rollup drops the whole branch and never tries to resolve
// the module. Behind an imported binding it cannot prove the branch is dead
// before resolution, so it attempts to resolve a path that is not in the repo
// and the build fails — which is exactly what broke the Vercel deploy.
const NotificationPlayground = import.meta.env.DEV
  ? lazy(() => import('./local/NotificationPlayground').catch(() => ({ default: () => null })))
  : null;
// DEV — logo animation experiment (remove before shipping)
const LogoAnimationPage = import.meta.env.DEV
  ? lazy(() => import('./local/LogoAnimation').catch(() => ({ default: () => null })))
  : null;
// DEV — Instant Match visual harness (every state, no backend needed)
const InstantMatchPreview = import.meta.env.DEV
  ? lazy(() => import('./local/InstantMatchPreview').catch(() => ({ default: () => null })))
  : null;

import HomeSkeleton from './features/feed/components/skeletons/HomeSkeleton';
import ProfilePageSkeleton from './features/profile/components/skeletons/ProfilePageSkeleton';

import CampusSkeleton from './features/campus/components/skeletons/CampusSkeleton';
import CrewSkeleton from './features/crew/components/skeletons/CrewSkeleton';
import CommunitiesPageSkeleton from './features/communities/components/directory/CommunitiesPageSkeleton';
import NotificationsPageFallback from './features/notifications/components/NotificationsPageFallback';
import SearchSkeleton from './features/search/components/skeletons/SearchSkeleton';
import SettingsSkeleton from './features/settings/components/skeletons/SettingsSkeleton';
import SavedPageSkeleton from './features/feed/components/skeletons/SavedPageSkeleton';
import MessagesRouteSkeleton from './features/messages/shared/components/skeletons/MessagesRouteSkeleton';
import GroupInviteLinkRoute from './features/messages/pages/GroupInviteLinkRoute';
import ActivityDetailSkeleton from './features/crew/components/ActivityDetailSkeleton';

function lazyRoute(componentImport) {
  // Route chunks are precached by the worker that owns this document. A new
  // worker is not activated until old clients close, so an active session keeps
  // access to the exact chunk set it started with. Unexpected import failures
  // reach the error boundary instead of wiping caches and reloading the app.
  return lazy(componentImport);
}

/**
 * The website's landing page — and not part of the native bundle.
 *
 * Gated on the folding constant rather than simply being unused there: the app
 * passes its own `homeElement`, but a `?? <LandingPage />` fallback still
 * references this binding, so without the gate Rollup keeps the dynamic import
 * and the native build carries 40 kB of marketing page it can never route to.
 */
const LandingPage = IS_MOBILE_BUILD
  ? null
  : lazyRoute(() => import('./features/auth/pages/LandingPage'));
/**
 * Where signing out lands, fetched while the sign-out cover is up so the
 * screen is ready the moment the cover lifts: the landing page on the website,
 * the login screen in the app (see SignOutOverlay).
 */
const preloadSignOutDestination = IS_MOBILE_BUILD
  ? () => preloadAuthScreens()
  : () => import('./features/auth/pages/LandingPage');
// A signed-out visitor's first screen, asked for now rather than once the
// session check has finished and its route renders.
if (!IS_MOBILE_BUILD && typeof window !== 'undefined') {
  const path = window.location.pathname.replace(/\/+$/, '') || '/';
  const early = {
    '/': () => !localStorage.getItem('currentUser') && import('./features/auth/pages/LandingPage'),
    '/login': () => Promise.all([AuthShell.preload(), LoginPage.preload()]),
    '/signup': () => Promise.all([AuthShell.preload(), SignupPage.preload()]),
    '/forgot-password': () => Promise.all([AuthShell.preload(), import('./features/auth/pages/ForgotPasswordPage')]),
  }[path];
  // A failed fetch is tried again when the route itself renders.
  if (early) Promise.resolve().then(early).catch(() => {});
}
const FeedRoute = lazyRoute(() => import('./features/feed/pages/FeedRoute'));
const CommunitiesRoute = lazyRoute(() => import('./features/communities/pages/CommunitiesRoute'));
const CommunitySearchRoute = lazyRoute(() => import('./features/communities/pages/CommunitySearchRoute'));
const CommunityDetailRoute = lazyRoute(() => import('./features/communities/pages/CommunityDetailRoute'));
const PostDetailRoute = lazyRoute(() => import('./features/feed/pages/PostDetailRoute'));
// The signed-out view of the same route. Lazy for the same reason every other
// route chunk is: it is never loaded for a session that has one.
const PublicPostPage = lazyRoute(() => import('./features/feed/pages/PublicPostPage'));
const MessagesRoute = lazyRoute(() => import('./features/messages/pages/MessagesRoute'));
const ProfilePage = lazyRoute(() => import('./features/profile/pages/ProfilePage'));
const SearchResultsRoute = lazyRoute(() => import('./features/search/pages/SearchResultsRoute'));
const ForgotPasswordPage = lazyRoute(() => import('./features/auth/pages/ForgotPasswordPage'));
const ResetPasswordPage = lazyRoute(() => import('./features/auth/pages/ResetPasswordPage'));
const SettingsRoute = lazyRoute(() => import('./features/settings/pages/SettingsRoute'));
const FindYourCrewPage = lazyRoute(() => import('./features/crew/pages/FindYourCrewPage'));
const ActivityDetailPage = lazyRoute(() => import('./features/crew/pages/ActivityDetailPage'));
const CreateActivityPage = lazyRoute(() => import('./features/crew/pages/CreateActivityPage'));
const CrewSearchRoute = lazyRoute(() => import('./features/crew/pages/CrewSearchRoute'));
const NotificationsRoute = lazyRoute(() => import('./features/notifications/pages/NotificationsRoute'));
const FollowRequestsRoute = lazyRoute(() => import('./features/notifications/pages/FollowRequestsRoute'));
const loadCampusPage = () => import('./features/campus/pages/CampusPage');
const CampusPage = lazyRoute(loadCampusPage);
const DirectoryPage = lazyRoute(() => import('./features/campus/pages/DirectoryPage'));
const CampusCommunitiesPage = lazyRoute(() => import('./features/campus/pages/CampusCommunitiesPage'));
const CampusEventsPage = lazyRoute(() => import('./features/campus-events/pages/CampusEventsPage'));
const CampusEventDetailPage = lazyRoute(() => import('./features/campus-events/pages/CampusEventDetailPage'));
// Fetched in idle time after boot as well as on navigation: the page is opened
// from Campus, and waiting for its chunk on the tap was a blank frame or more
// before anything (the status bar colour included) could change.
const loadConfessionsPage = () => import('./features/confessions/pages/ConfessionsPage');
const ConfessionsPage = lazyRoute(loadConfessionsPage);
if (typeof window !== 'undefined') {
  const warm = () => { loadConfessionsPage().catch(() => {}); }; // a failure resurfaces on navigation
  if (typeof window.requestIdleCallback === 'function') window.requestIdleCallback(warm, { timeout: 8000 });
  else setTimeout(warm, 4000);
}
const SavedPage = lazyRoute(() => import('./features/feed/pages/SavedPage'));
// The legal pages are website-only. In the installed app each of their routes
// opens the page on the website instead (OpenLegalOnWebsite), and these are
// gated on the folding constant so the documents are not bundled into the APK.
const OpenLegalOnWebsite = IS_MOBILE_BUILD ? lazyRoute(() => import('./features/info/pages/OpenLegalOnWebsite')) : null;

/**
 * Boundary options for the website's public pages — landing, About, the legal
 * documents and Help. They have no shell to keep, so a crash there shows the
 * error screen over the whole viewport rather than as a card on the page
 * gradient. The installed app's opening screen is not one of them.
 */
const PUBLIC_PAGE_BOUNDARY = { fullScreen: true };

/**
 * A legal page route's element: the page on the website, a hand-off to it in
 * the app. Each route keeps a literal `path:` key, which seoRoutes.test.js reads
 * out of this file to check every path is routed on Vercel.
 */
const legalElement = (path, Page, documentType) => (IS_MOBILE_BUILD
  ? <OpenLegalOnWebsite path={path} />
  : <StaticRoute>{withBoundary(<Page documentType={documentType} />, null, PUBLIC_PAGE_BOUNDARY)}</StaticRoute>);

/**
 * Wraps a route element with a scoped error boundary and suspense fallback.
 * @param {JSX.Element} element - The route element to wrap.
 * @param {JSX.Element} [fallback] - Custom skeleton. Defaults to full-page shell for public routes.
 */
function withBoundary(element, fallback = null, boundaryProps = {}) {
  if (!element) return null;
  // element.type is the lazy component reference — unique per route.
  // Keying the boundary on it ensures React mounts a fresh boundary
  // instance for every distinct page, so a stale hasError never bleeds
  // into an unrelated route.
  const boundaryKey = element.type;
  return (
    <QueryErrorResetBoundary key={boundaryKey}>
      {({ reset }) => (
        <RouteErrorBoundary key={boundaryKey} resetKey={boundaryKey} onResetQueries={reset} {...boundaryProps}>
          <Suspense fallback={fallback}>
            {element}
          </Suspense>
        </RouteErrorBoundary>
      )}
    </QueryErrorResetBoundary>
  );
}


/**
 * Routes that render something for a signed-out visitor instead of bouncing
 * them to the landing page.
 *
 * An ALLOW-LIST, matching the direction `PUBLIC_ROUTES` in config/seo.js takes,
 * and for the same reason: every app route is private unless it is deliberately
 * listed here, rather than private until someone remembers to exclude it.
 *
 * `/post/:id` is here because it is the URL Meetifyy posts are shared with. The
 * whole external sharing pipeline — the canonical link, the server-rendered Open
 * Graph metadata, the share card — exists to get somebody to a post, and
 * bouncing them to a sign-in wall at the final step wastes all of it. The
 * component it renders publishes only what the share card already published;
 * see PublicPostPage.
 *
 * Each entry parses its OWN parameters out of the path and passes them down.
 * `useParams` is not available to these components: this gate short-circuits
 * the parent layout route, so the child route carrying `:id` never matches and
 * a `useParams()` call inside the rendered component returns `{}`. That failed
 * silently — the page mounted, asked for a post with no id, and rendered "post
 * not found" for every valid link.
 */
const PUBLIC_VIEW_ROUTES = [
  {
    match: (path) => /^\/post\/([^/]+)$/.exec(path),
    render: ([, postId]) => <PublicPostPage postId={postId} />,
  },
];

/**
 * Gets Campus ready before it is opened: its code always, and for someone with
 * no verified college the join screen's hero image, decoded. Opening Campus
 * used to fetch the chunk on the tap, so an unverified user watched the hub's
 * skeleton turn into the join screen as it arrived. Code and the one picture
 * only, in idle time after sign-in: the page's data (the college list, the
 * hub's content) is still fetched only when the page is visited.
 */
function CampusWarmup() {
  const { isLoggedIn, currentUser } = useAuth();
  const knowsAffiliation = hasAffiliationField(currentUser);
  const unverified = knowsAffiliation && !isAffiliationActive(currentUser?.campusAffiliation);
  useEffect(() => {
    if (!isLoggedIn) return undefined;
    let cancelled = false;
    const warm = () => {
      if (cancelled) return;
      loadCampusPage().catch(() => {}); // a failure resurfaces on navigation
      if (unverified) warmCampusHero();
    };
    if (typeof window.requestIdleCallback === 'function') {
      const id = window.requestIdleCallback(warm, { timeout: 6000 });
      return () => { cancelled = true; window.cancelIdleCallback?.(id); };
    }
    const t = setTimeout(warm, 3000);
    return () => { cancelled = true; clearTimeout(t); };
  }, [isLoggedIn, unverified]);
  return null;
}

/** The signed-in redirect: navigates, then forgets the stored destination. */
function RedirectAfterSignIn({ to }) {
  useEffect(() => {
    clearRedirectIntent();
  }, []);
  return <Navigate to={to} replace />;
}

function ProtectedRoute({ children }) {
  const { isLoggedIn, authStatus } = useAuth();
  const location = useLocation();
  // Nothing is decided until initialization has finished. Rendering null keeps
  // the launch shell — which is still covering the page — over a tree that has
  // no answer to route on yet.
  if (authStatus === AUTH_STATUS.INITIALIZING) return null;
  if (!isLoggedIn) {
    // A url that matches no route is not a page to sign in for, it is a page
    // that does not exist. Sending it to '/' made every dead link answer 200
    // with the landing page (a soft 404), and stored a redirect intent that
    // would drop the user back on the same dead url right after signing in.
    //
    // `isKnownAppRoute` is the same predicate the edge uses to choose between
    // the SPA shell and a real 404 response, so the status code and the page
    // the visitor sees always agree.
    if (!isKnownAppRoute(location.pathname)) {
      return <PublicNotFound />;
    }
    // Returning here rather than inside the dashboard shell is deliberate: the
    // shell's header, sidebar and bottom nav are all built from `currentUser`,
    // which does not exist. The public view brings the landing chrome instead.
    const path = normalisePathname(location.pathname);
    for (const route of PUBLIC_VIEW_ROUTES) {
      const params = route.match(path);
      if (params) {
        return <Suspense fallback={null}>{route.render(params)}</Suspense>;
      }
    }
    // Remember the deep link so signing in returns the user to the page they
    // actually asked for. History state can't carry it: the user walks through
    // the landing page and login before it is needed.
    setRedirectIntent(location.pathname + location.search + location.hash);
    return <Navigate to="/" replace state={{ from: location }} />;
  }
  // Both gates wrap rather than redirect: neither a suspended account nor one
  // inside its deletion window has anywhere to be sent, and a dedicated route
  // would just be somewhere to navigate away from. Each renders its notice over
  // every authenticated page and renders the page untouched for everyone else.
  // The server refuses the underlying requests regardless, so these are the
  // explanation, not the enforcement.
  //
  // Deletion is checked outermost: an account can be both suspended and
  // pending deletion, and in that case the recoverable state is the one the
  // person can still act on.
  return (
    <AccountDeletionGate>
      <SuspensionGate>
        {/* Innermost of the three: a suspended or deleting account has a more
            specific screen to see, and asking someone to accept new Terms for a
            product they cannot use would be both confusing and pointless. The
            server orders the gates the same way, in JwtGuard. */}
        <LegalUpdateGate>
          {/* Every account goes through the product introduction once. Until
              it has, this renders that instead of the app, so neither Home nor
              the two prompts below can appear under or before it. */}
          <IntroductionGate>
            {children}
            {/* Sits inside the gates on purpose: an account that is suspended or
                being deleted should not be congratulated on being verified. */}
            <VerifiedWelcome />
            {/* Same gates, same reason. Asks for gender / a personal login
                email when the server flags them; dismissible, never blocking. */}
            <ProfileCompletionModal />
          </IntroductionGate>
        </LegalUpdateGate>
      </SuspensionGate>
    </AccountDeletionGate>
  );
}

function PublicRoute({ children }) {
  const { isLoggedIn, authStatus } = useAuth();
  const location = useLocation();
  // The landing page lives behind this gate, and this line is what stops it
  // being rendered to somebody who turns out to be signed in. It must key on
  // "still deciding", not on "not signed in" — those were the same value once,
  // and that is exactly how the landing page came to flash on every refresh.
  if (authStatus === AUTH_STATUS.INITIALIZING) return null;
  if (isLoggedIn) {
    // The last signup step runs after the OTP has been verified, so the user is
    // authenticated while still inside the flow. Redirecting them here would
    // strand the signup one step from the end.
    if (location.pathname === '/signup' && isSignupInProgress()) {
      return children;
    }
    // Land on the page the user originally asked for, if there was one (a
    // group invite link, a post). Read here, cleared once the redirect has
    // committed: clearing it while rendering lost it to a second render.
    return <RedirectAfterSignIn to={peekRedirectIntent() || '/home'} />;
  }
  return children;
}

/**
 * Scroll restoration, which starts by going to the top: a visitor already
 * reading the page the HTML came with stays where they are. Going to any other
 * page takes that one away.
 */
function PageScroll() {
  const { pathname } = useLocation();
  const [start] = useState(() => ({ pathname, y: hasStaticPage() ? window.scrollY : 0 }));
  useLayoutEffect(() => {
    if (start.y) window.scrollTo({ top: start.y, behavior: 'instant' });
  }, [start]);
  useLayoutEffect(() => {
    if (pathname !== start.pathname) dropStaticPage();
  }, [pathname, start]);
  return <ScrollRestoration />;
}

/**
 * Routes that render the same thing signed in or out — the legal pages, About,
 * Help, and the password reset.
 *
 * It still waits for auth to resolve rather than rendering immediately: some of
 * these pages read `currentUser` further down, and rendering them against a
 * half-known session made them flash the signed-out variant first.
 */
function StaticRoute({ children }) {
  const { authStatus } = useAuth();
  if (authStatus === AUTH_STATUS.INITIALIZING) return null;
  return children;
}

import SuspensionGate from './shared/components/SuspensionGate';
import AccountDeletionGate from './shared/components/AccountDeletionGate';
import LegalUpdateGate from './shared/components/LegalUpdateGate';
import IntroductionGate from './features/introduction/IntroductionGate';
import VerifiedWelcome from './shared/components/VerifiedWelcome';
import ProfileCompletionModal from './shared/components/ProfileCompletion';
import NotFoundState from './shared/components/ui/NotFoundState';
/*
 * Lazy: the public 404 brings the landing page's navbar, and with it
 * framer-motion — which made it, not any screen people actually open, the
 * reason the whole animation engine sat in the startup bundle. It is only ever
 * shown for a dead link.
 */
const LazyPublicNotFound = lazy(() => import('./shared/components/PublicNotFound'));
function PublicNotFound() {
  return (
    <Suspense fallback={null}>
      <LazyPublicNotFound />
    </Suspense>
  );
}

/**
 * NotFound — shown for authenticated users who hit an unmatched route.
 * Keeps the shell (header + sidebar) mounted.
 */
function NotFound() {
  const { isLoggedIn } = useAuth();
  // Signed-out visitors no longer reach this: ProtectedRoute renders
  // PublicNotFound for them, with the landing chrome rather than the dashboard
  // shell, which a session is required to build. Kept as a guard so the branch
  // stays correct if this catch-all is ever moved out of the auth boundary.
  if (!isLoggedIn) return <PublicNotFound />;
  return (
    <main style={{ gridColumn: '2 / -1', width: '100%', maxWidth: 'none', margin: 0, padding: 0 }}>
      <NotFoundState type="page" coverPage={true} />
    </main>
  );
}

/**
 * App — router is created inside the component so it can use React context
 * (auth, query clients, etc.) in future data loaders without needing workarounds.
 *
 * Each route element is wrapped individually in <RouteErrorBoundary> so a crash
 * on one page never unmounts the surrounding shell (header, sidebar, bottom nav).
 */
/**
 * @param {object} props
 * @param {React.ReactNode} [props.homeElement]
 *   What `/` renders for a signed-out visitor. Defaults to the landing page,
 *   which is what the website wants.
 *
 *   The native build passes its own opening screen instead. A landing page is a
 *   marketing surface — it explains Meetifyy to a stranger and asks them to
 *   sign up — and someone opening the installed app has already done both.
 *   This is the ONLY route the app overrides; every other screen is this same
 *   table, unchanged.
 * @param {React.ComponentType} [props.feedRoute]
 *   The `/home` page, already loaded. The website leaves it out and Home is a
 *   route chunk like every other page. The native build passes the component
 *   itself: Home is where a signed-in launch opens, and as a lazy route its
 *   first render suspended on a chunk of some fifty small files, each one a
 *   round trip to the native asset server, before the first screen could draw.
 * @param {React.ReactNode} [props.rootExtras]
 *   Rendered once inside the router root, beside the app-wide mounts. The
 *   native build uses it for its inbound-link navigator, which needs the
 *   router's `navigate`; the website passes nothing.
 */
export default function App({ homeElement, rootExtras = null, feedRoute = null }) {
  /*
   * The keyboard geometry (`--kb-inset`, `--kb-layout-shift`, `--app-vh`,
   * `data-text-entry`, `data-keyboard-open`), published for every screen.
   *
   * At the root, not in DashboardLayoutWrapper where it used to be: sign-in,
   * sign-up and onboarding render outside that layout and had none of it, so
   * their full-height backdrops re-laid out under the keyboard. One instance
   * only: the hook zeroes the variables in its cleanup, so a second copy
   * unmounting would blank them underneath the one still running.
   */
  useKeyboardInset();
  // NOTE: This router is created inside the App component using useMemo so that
  // nested route elements and hooks (like ProtectedRoute, SocketManager) can
  // safely consume context from AuthProvider, which wraps App in main.jsx.
  // Do not restructure App to wrap AuthProvider; outer context must remain wrapper.
  const router = useMemo(() => {
  const HomeRoute = feedRoute ?? FeedRoute;
  return createBrowserRouter([
    {
      path: '/',
      element: (
        <ErrorBoundary>
          <SmartBackTracker />
          <PageMetadata />
          <OverlayHistoryBridge />
          <PageScroll />
          <SocketManager />
          <OfflineNotice />
          <PushSync />
          <NotificationLabMount />
          <CookieBanner />
          <CookiePreferencesModal />
          <SignOutOverlay preloadDestination={preloadSignOutDestination} />
          <CampusWarmup />
          {rootExtras}
          <Outlet />
        </ErrorBoundary>
      ),
      children: [
        {
          path: '/',
          element: (
            <PublicRoute>
              {withBoundary(homeElement ?? (LandingPage ? <LandingPage /> : null), null, homeElement ? {} : PUBLIC_PAGE_BOUNDARY)}
            </PublicRoute>
          ),
        },
        {
          element: (
            <PublicRoute>
              <AuthShell>
                <Outlet />
              </AuthShell>
            </PublicRoute>
          ),
          children: [
            {
              path: '/login',
              element: withBoundary(<LoginPage />, null),
            },
            {
              path: '/signup',
              element: withBoundary(<SignupPage />, null),
            },
            {
              path: '/forgot-password',
              element: withBoundary(<ForgotPasswordPage />),
            },
          ],
        },
        {
          path: '/reset-password',
          element: (
            // StaticRoute, not PublicRoute: the link must also work for someone
            // who is signed in on this browser.
            <StaticRoute>
              <AuthShell>
                {withBoundary(<ResetPasswordPage />)}
              </AuthShell>
            </StaticRoute>
          ),
        },
        {
          path: '/about',
          element: <StaticRoute>{withBoundary(<AboutPage />, null, PUBLIC_PAGE_BOUNDARY)}</StaticRoute>,
        },
        {
          path: '/privacy-policy',
          element: legalElement('/privacy-policy', LegalPage, 'PRIVACY_POLICY'),
        },
        {
          path: '/terms-and-conditions',
          element: legalElement('/terms-and-conditions', LegalPage, 'TERMS_OF_SERVICE'),
        },
        {
          path: '/terms',
          element: <Navigate to="/terms-and-conditions" replace />,
        },
        {
          path: '/community-guidelines',
          element: legalElement('/community-guidelines', LegalPage, 'COMMUNITY_GUIDELINES'),
        },
        {
          path: '/cookie-policy',
          element: legalElement('/cookie-policy', LegalPage, 'COOKIE_POLICY'),
        },
        {
          path: '/help-and-support',
          element: legalElement('/help-and-support', HelpSupportPage),
        },
        {
          path: '/support',
          element: <Navigate to="/help-and-support" replace />,
        },
        {
          path: '/help',
          element: <Navigate to="/help-and-support" replace />,
        },
        {
          // The old contact page was a frontend-only form that recorded nothing
          // and mailed nobody; Help & Support replaces it end to end. Kept as a
          // redirect rather than removed, because /contact is already linked
          // from outside the app and from older emails.
          path: '/contact',
          element: <Navigate to="/help-and-support" replace />,
        },
        // -- DEV PREVIEW - delete this route before shipping ------------------
        // Gated on IS_DEV_BUILD like its three neighbours. It was not, so
        // /dev/critical-error was a live route on the production site: a
        // crawlable URL that renders a full-screen error page under the real
        // domain. robots.txt disallows /dev, but a disallowed URL can still be
        // listed from an external link, and the fix for a page that should not
        // exist in production is to not ship it.
        ...(IS_DEV_BUILD ? [
          {
            path: '/dev/critical-error',
            element: <CriticalErrorScreen onRetry={() => window.location.reload()} />,
          },
        ] : []),
        ...(IS_DEV_BUILD && NotificationPlayground ? [
          {
            path: '/dev/notifications',
            element: <Suspense fallback={null}><NotificationPlayground /></Suspense>,
          }
        ] : []),
        ...(IS_DEV_BUILD && InstantMatchPreview ? [
          {
            path: '/dev/instant-match',
            element: <StaticRoute><Suspense fallback={null}><InstantMatchPreview /></Suspense></StaticRoute>,
          }
        ] : []),
        // DEV — logo animation experiment
        ...(IS_DEV_BUILD && LogoAnimationPage ? [
          {
            path: '/logo-animation',
            element: <StaticRoute><Suspense fallback={null}><LogoAnimationPage /></Suspense></StaticRoute>,
          }
        ] : []),
        // ----------------------------------------------------------------------
        {
          element: (
            <ProtectedRoute>
              <Outlet />
            </ProtectedRoute>
          ),
          children: [
            {
              element: <DashboardLayoutWrapper />,
              children: [
            { path: '/home',                       element: withBoundary(<HomeRoute />, <HomeSkeleton />) },
            { path: '/search',                     element: withBoundary(<SearchResultsRoute />, <SearchSkeleton />) },
            { path: '/communities',                element: withBoundary(<CommunitiesRoute />, <CommunitiesPageSkeleton />) },
            { path: '/communities/search',         element: withBoundary(<CommunitySearchRoute />, null) },
            { path: '/communities/:id',            element: withBoundary(<CommunityDetailRoute />, null), handle: { wide: true } },
            { path: '/messages/:param1?/:param2?', element: withBoundary(<MessagesRoute />, <MessagesRouteSkeleton />), handle: { wide: true } },
            // /inbox was the old prefix for the same screens. It stays routable
            // for existing links but redirects, so Messages has exactly one
            // canonical URL per conversation.
            { path: '/inbox/*',                    element: <LegacyPathRedirect from="/inbox" to="/messages" /> },
            // An invite link: opens the group preview over Messages.
            { path: '/g/:code',                    element: <GroupInviteLinkRoute /> },
            { path: '/post/:id',                   element: withBoundary(<PostDetailRoute />, null) },
            { path: '/profile/:profileUsername?',  element: withBoundary(<ProfilePage />, <ProfilePageSkeleton />) },
            { path: '/settings',                   element: withBoundary(<SettingsRoute />, <SettingsSkeleton />), handle: { wide: true } },
            { path: '/settings/:panel',            element: withBoundary(<SettingsRoute />, <SettingsSkeleton />), handle: { wide: true } },
            { path: '/notifications',              element: withBoundary(<NotificationsRoute />, <NotificationsPageFallback />), handle: { wide: true } },
            { path: '/notifications/follow-requests', element: withBoundary(<FollowRequestsRoute />, null), handle: { wide: true } },
            { path: '/campus',                     element: withBoundary(<CampusPage />, <CampusSkeleton />), handle: { wide: true } },
            { path: '/campus/directory',           element: withBoundary(<OnlineOnlyPage><DirectoryPage /></OnlineOnlyPage>, null), handle: { wide: true } },
            { path: '/campus/communities',         element: withBoundary(<OnlineOnlyPage><CampusCommunitiesPage /></OnlineOnlyPage>, null), handle: { wide: true } },
            { path: '/campus/events',              element: withBoundary(<OnlineOnlyPage><CampusEventsPage /></OnlineOnlyPage>, null), handle: { wide: true } },
            { path: '/campus/events/:id',          element: withBoundary(<OnlineOnlyPage><CampusEventDetailPage /></OnlineOnlyPage>, null), handle: { wide: true } },
            { path: '/campus/confessions',         element: withBoundary(<OnlineOnlyPage><ConfessionsPage /></OnlineOnlyPage>, null), handle: { wide: true } },
            { path: '/campus/confessions/:id',     element: withBoundary(<OnlineOnlyPage><ConfessionsPage /></OnlineOnlyPage>, null), handle: { wide: true } },
            { path: '/crew',                       element: withBoundary(<FindYourCrewPage />, <CrewSkeleton />), handle: { wide: true } },
            { path: '/crew/search',                element: withBoundary(<CrewSearchRoute />, null) },
            { path: '/crew/create',                element: withBoundary(<CreateActivityPage />, null), handle: { wide: true } },
            { path: '/crew/:id',                   element: withBoundary(<ActivityDetailPage />, <ActivityDetailSkeleton />), handle: { wide: true } },
            { path: '/saved',                      element: withBoundary(<SavedPage />, <SavedPageSkeleton />) },
            { path: '*',                           element: withBoundary(<NotFound />) },
          ],
        },
      ],
    },
  ],
},
// No sibling catch-all here: the root layout route already matches every path,
// so an unmatched URL is handled by the '*' child inside the dashboard shell
// above. A second catch-all at this level is unreachable, and having one
// invited the assumption that unknown URLs bounce to the landing page — they
// don't, and shouldn't: they render Not Found with the shell intact.
], {
  future: {
    v7_startTransition: true,
  }
});
  }, [homeElement, rootExtras, feedRoute]);

  return <RouterProvider router={router} />;
}
