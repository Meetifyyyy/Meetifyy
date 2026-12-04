import { createContext, useContext, useState, useEffect, useCallback, useMemo, useRef } from 'react';
import {
  usersApi,
  apiClient,
  authApi,
  getBackendUrl,
  rememberCsrfToken,
  forgetCsrfToken,
  rememberSessionTokens,
  forgetSessionTokens,
  mayHaveCookieSession,
  whenSessionReady,
} from '@shared/api/apiClient';
import { useSavedActivitiesStore } from '../stores/savedActivitiesStore';
import { getCollegeName } from '@shared/utils/user';
import { idbClearAll } from '@shared/lib/idb';
import { clearAllDrafts } from '@shared/lib/drafts';
import { mediaCache } from '@shared/utils/MediaCacheManager';
import { useQueryClient } from '@tanstack/react-query';
import { IS_MOBILE_BUILD } from '@config';
import { beginSignOut, signOutCleared } from '@shared/lib/signOutFlow';
import { propagateUserMedia } from '@shared/utils/propagateUserMedia';
import { suppressRedirectIntent, allowRedirectIntent } from '@shared/utils/redirectIntent';

import { supabase, isSupabaseConfigured, forgetProviderSession } from '@shared/lib/supabase';
import { describeNetworkError, logNetworkFailure } from '@shared/utils/networkErrors';
import { addBreadcrumb, clearMonitoringUser, setMonitoringUser } from '@shared/lib/monitoring';
export { supabase, isSupabaseConfigured };

/**
 * How long to wait for signup before calling it failed.
 *
 * Supabase sends the confirmation email inside the signup request itself
 * (`mailer_autoconfirm: false`), so this call is only as fast as the mail
 * provider behind it — and since signup is now proxied, our backend is waiting
 * on that same provider before it can answer. The browser's own timeout is
 * minutes, which on a stalled provider leaves the user staring at a spinner
 * with no idea whether their account was created. Twenty-five seconds is far
 * longer than a healthy signup (measured: well under a second to reach the
 * server) and short enough to fail honestly.
 */
const SIGNUP_TIMEOUT_MS = 25_000;

/**
 * The host signup actually talks to, named in errors so a failure is traceable.
 *
 * This is our API, not Supabase, since signup was moved behind
 * `POST /api/auth/signup` — the backend is the only place a per-IP and
 * per-address budget can be enforced on a call that sends mail. Resolved
 * lazily because `getBackendUrl()` can change origin at runtime: the client
 * fails over to a same-origin proxy prefix on campus networks that blocklist
 * the API's own hostname, and an error naming the wrong host sends whoever
 * reads it to the wrong system.
 */
const signupHost = () => {
  try {
    return new URL(getBackendUrl(), window.location.origin).host;
  } catch {
    return '';
  }
};

/**
 * Rejects with a TimeoutError if the promise has not settled in time.
 *
 * Deliberately not a retry: retrying a signup that may already have created an
 * account is how people end up with duplicates and two confirmation emails. The
 * point is to stop waiting and say so.
 */
function withTimeout(promise, ms) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      const err = new Error(`Timed out after ${Math.round(ms / 1000)}s`);
      err.name = 'TimeoutError';
      reject(err);
    }, ms);
    promise.then(
      (value) => { clearTimeout(timer); resolve(value); },
      (err) => { clearTimeout(timer); reject(err); },
    );
  });
}

/**
 * What the user is told when authentication cannot run at all.
 *
 * The thrown message from here reaches the sign-in form's error banner
 * verbatim, and it used to read "Supabase is not configured." — the name of an
 * internal dependency, in front of someone trying to sign in, describing a
 * situation they cannot act on. The condition is a build or deployment fault,
 * so the honest user-facing statement is that the service is unavailable; the
 * detail belongs in the console, where whoever can fix it is looking.
 */
const AUTH_UNAVAILABLE =
  'Sign-in is temporarily unavailable. Please try again shortly.';

const AuthContext = createContext(null);

/**
 * The three states a boot can be in, and the only three.
 *
 * `initializing` is not "loading data" — it is "we do not yet know whether
 * anybody is signed in". Nothing may route on that question until it is
 * answered, which is the whole reason this is an explicit value rather than a
 * boolean that several code paths each felt entitled to clear.
 *
 * What it replaces: a `loading` flag that the provider's auth listener set to
 * false the moment it saw an `INITIAL_SESSION` event. That event fires with a
 * null session on every reload, because the provider session lives in memory
 * and memory is empty after a reload — so `loading` went false while the
 * cookie probe was still in flight, `isLoggedIn` was still false, and the
 * router did the only thing it could with the answer it was given: it rendered
 * the landing page. A few hundred milliseconds later the probe came back, the
 * session appeared, and the app redirected to /home. That is the flash of
 * landing page on refresh, and it is also why signing in looked like it had
 * immediately signed the user out again.
 */
export const AUTH_STATUS = Object.freeze({
  INITIALIZING: 'initializing',
  AUTHENTICATED: 'authenticated',
  UNAUTHENTICATED: 'unauthenticated',
});

/** Set while a recovery link owns this tab; the reset page handles it alone. */
function isRecoveryPending() {
  try {
    return sessionStorage.getItem('sb-pwreset-pending') === '1';
  } catch {
    return false;
  }
}

/**
 * Everything a previous user could have left behind in this browser.
 *
 * Listed in one place and used by every exit path — sign-out, a session the
 * server has refused, and a boot that finds a different account than the one
 * cached here. Leaving any of it is how one person's browser shows another
 * person's name, saved posts or follow list for the first second after they
 * sign in.
 */
/**
 * Whose data is on this device, kept when a launch signs out without knowing
 * whether the session ended (see the boot `signedOut`). Not session-scoped
 * itself: it must outlive the purge it guards.
 */
const PREVIOUS_ACCOUNT_KEY = 'meetifyy_previous_account';

const SESSION_SCOPED_KEYS = [
  // Which video posters this device found blank, keyed by media path (chat
  // attachments included): a record of what the account viewed.
  'meetifyy_poster_verdicts_v1',
  'currentUser',
  'loggedIn',
  'meetifyy_recent_searches',
  'meetify_muted_communities',
  'read_invitations',
  'meetify_following_list',
  'meetify_followers_list',
  'meetify_show_community_details',
  // The installed app's last Home feed page, shown at launch (see
  // mobile/feedSnapshot.js).
  'meetifyy_feed_snapshot_v1',
  // Which pictures the app keeps for offline, by screen (the bytes are in a
  // `meetifyy-images…` cache, deleted below). See mobile/offlineFeedMedia.js.
  'meetifyy_offline_media_v1',
  // Where message catch-up resumes from. Another account must start from its
  // own window, not from the point the previous one had reached.
  'meetifyy_last_socket_sync',
];

/**
 * Drops every client-side store that holds one user's data.
 *
 * Separate from storage because these live in memory and in IndexedDB: the
 * saved-activities store, the post cache, and the service worker's API cache —
 * which is keyed by URL alone and has no idea who was signed in when it
 * recorded a response. On a shared machine that cache is how the next person is
 * served the previous person's feed.
 */
/**
 * The longest a sign-out waits under its cover for the caches and the server.
 * Past it the next screen is shown anyway; what is still running finishes in
 * the background.
 */
const SIGN_OUT_WAIT_CAP_MS = 2500;

function resetClientStateForNewUser(queryClient) {
  // Every asynchronous part, so a sign-out can wait for the device to really
  // be empty (see `logout`); the session switch path does not wait.
  const pending = [];
  /**
   * The server-data cache, and the reason this parameter exists.
   *
   * Everything else in this function was already being cleared; the React Query
   * cache was not, and it is the largest thing in the browser holding one
   * person's data. Defaults are `staleTime: 30s` and `gcTime: 15min`, so on a
   * shared machine the next person to sign in could be rendered the previous
   * person's feed, messages, notifications and profile from memory, for as long
   * as it took each query to refetch. Nothing in the UI distinguishes a cached
   * answer from a fresh one.
   *
   * `clear()` rather than `invalidateQueries()`: invalidation marks data stale
   * but keeps it, and keeping it is the problem.
   */
  queryClient?.clear();

  useSavedActivitiesStore.getState().clearAll?.();
  pending.push(idbClearAll().catch((e) => console.error('Failed to clear local cache', e)));

  /**
   * Cached conversations.
   *
   * A separate database (`meetifyy_messages`) from the one `idbClearAll` empties,
   * and nothing cleared it on sign-out, so the message bodies of the previous
   * account stayed on disk for the next person to use the device. Imported
   * lazily: it is only needed on this exit path, and the entry chunk should not
   * carry the messaging cache for it.
   */
  pending.push(import('../../features/messages/shared/utils/idbMessages')
    .then(({ idbClearMessages }) => idbClearMessages())
    .catch(() => {}));
  // Which messages were already counted as unread, and which membership
  // events were already applied: the next account can share a group with
  // this one, and must count its messages for itself.
  pending.push(import('../../features/messages/shared/utils/conversationList')
    .then(({ resetConversationListMemory }) => resetConversationListMemory())
    .catch(() => {}));
  pending.push(import('../../features/messages/shared/utils/groupMembership')
    .then(({ resetMembershipEventMemory }) => resetMembershipEventMemory())
    .catch(() => {}));
  // Unsent text the composers kept for this account, and photos picked for a
  // post that was never published (a separate database, which nothing used to
  // clear: the next person on the device could read them).
  // Synchronously, before a switch writes the next account's markers.
  clearAllDrafts();
  pending.push(import('@shared/utils/draftImageCache')
    .then(({ clearDraftImages }) => clearDraftImages())
    .catch(() => {}));
  // Voice notes recorded but not sent yet, held in memory per chat.
  pending.push(import('../../features/messages/hooks/useVoiceRecorder')
    .then(({ clearKeptVoiceNotes }) => clearKeptVoiceNotes())
    .catch(() => {}));
  // And the outbox's in-memory state: which chats have a send pending. Its
  // stored entries went with the message cache above.
  pending.push(import('../../features/messages/shared/utils/outboxClient')
    .then(({ outbox }) => outbox.reset())
    .catch(() => {}));

  /**
   * Private media.
   *
   * `mediaCache` holds the previous account's signed URLs in memory (and a
   * public-URL index in localStorage). Clearing it also bumps its generation, so
   * a signing request still in flight for the previous account is discarded
   * instead of being written back after the switch.
   */
  mediaCache.clear();
  // Which posters were blank, by media path (what this account looked at).
  pending.push(import('@shared/utils/posterCheck')
    .then(({ forgetPosterVerdicts }) => forgetPosterVerdicts())
    .catch(() => {}));
  // Frames this device drew for posterless videos, chat media included.
  pending.push(import('@shared/utils/generatedPoster')
    .then(({ forgetGeneratedPosters }) => forgetGeneratedPosters())
    .catch(() => {}));

  if (typeof caches !== 'undefined') {
    pending.push(caches
      .keys()
      .then((names) =>
        Promise.all(
          names
            // `meetifyy-images*` holds image bytes the service worker fetched,
            // which on a shared machine includes whatever the previous person
            // looked at. Public images simply download again.
            .filter((n) => n.startsWith('meetifyy-api') || n.startsWith('meetifyy-images'))
            .map((n) => caches.delete(n)),
        ),
      )
      .catch(() => {}));
  }
}

function clearSessionScopedStorage() {
  try {
    SESSION_SCOPED_KEYS.forEach((key) => localStorage.removeItem(key));
  } catch (_) {
    // Storage disabled: nothing was written, so nothing needs removing.
  }
  try {
    sessionStorage.removeItem('meetifyy_signup_data');
    sessionStorage.removeItem('meetifyy_api_failover');
  } catch (_) {}
}

function isValidUser(u) {
  return (
    u !== null &&
    typeof u === 'object' &&
    typeof u.id === 'string'
  );
}

/**
 * The installed app's account as this device last left it, read synchronously
 * so the first render can already be the signed-in app.
 *
 * `loggedIn` is written by `adoptUser` and removed by every sign-out, so it
 * says the last launch ended signed in. The boot used to wait for the Keystore
 * read before believing it: about 250 ms of an otherwise idle page on a
 * mid-range phone, with the splash held over an empty document. The read still
 * happens and still decides (see the boot effect): a launch whose credential
 * turns out to be missing signs out exactly as before, only after showing the
 * saved screen instead of the splash. Nothing is sent on this basis: every
 * request waits for the stored credential in the transport, as it always did.
 *
 * The installed app only. A browser may be a shared machine, and its session
 * is a cookie that can end without this document hearing of it.
 */
function readHeldAccount() {
  if (!IS_MOBILE_BUILD || !isSupabaseConfigured) return null;
  try {
    if (localStorage.getItem('loggedIn') !== 'true') return null;
    const held = JSON.parse(localStorage.getItem('currentUser') || 'null');
    return isValidUser(held) ? held : null;
  } catch (_) {
    return null;
  }
}

export function AuthProvider({ children }) {
  // AuthProvider is mounted inside QueryClientProvider (see main.jsx), so the
  // query cache is available here. This is what lets a profile-image change
  // propagate from one place instead of every call site remembering to do it.
  const queryClient = useQueryClient();

  /**
   * Held in a ref so the teardown callbacks below can reach the cache without
   * taking a dependency on its identity.
   *
   * `useQueryClient()` returns a stable instance in practice, but depending on
   * that is needless: putting it in a `useCallback` dep array makes every
   * consumer of `clearLocalSession` and `adoptUser` re-subscribe whenever the
   * identity changes, and anything that mistakenly returns a fresh object —
   * a test double, a future provider change — turns that into a render loop
   * rather than a wasted allocation.
   */
  const queryClientRef = useRef(queryClient);
  queryClientRef.current = queryClient;

  // Read once, before the first render: see readHeldAccount.
  const heldAccountRef = useRef(undefined);
  if (heldAccountRef.current === undefined) heldAccountRef.current = readHeldAccount();
  const heldAccount = heldAccountRef.current;

  const [currentUser, setCurrentUser] = useState(() => {
    if (heldAccount) return heldAccount;
    try {
      const savedUser = localStorage.getItem('currentUser');
      if (savedUser) {
        const parsed = JSON.parse(savedUser);
        if (isValidUser(parsed)) {
          return parsed;
        }
      }
    } catch (e) {}
    return null;
  });
  
  /**
   * A thin view of the identity behind the session, for the few call sites that
   * want it (the realtime socket, the settings screen's fallback address).
   *
   * It is NOT what "signed in" is decided from any more. It used to be — the
   * provider's session object was the source of truth — and since that object
   * lives in memory it was empty after every reload, which made a refresh
   * indistinguishable from a sign-out.
   */
  const [session, setSession] = useState(() => (
    heldAccount ? { user: { id: heldAccount.id, email: heldAccount.email || '' } } : null
  ));

  /**
   * The one place the app's answer to "is anybody signed in?" comes from.
   *
   * Written exactly once per boot, by `initialize` below, and after that only
   * by an explicit sign-in or sign-out. No provider event moves it, which is
   * what stops two listeners racing to overwrite a valid session with a stale
   * one.
   */
  const [authStatus, setAuthStatus] = useState(
    heldAccount ? AUTH_STATUS.AUTHENTICATED : AUTH_STATUS.INITIALIZING,
  );
  /**
   * True while the signed-in user is the profile this device saved last time
   * and the server has not yet answered for it (the boot check was 'unknown':
   * offline, rate-limited, a deploy in progress — or the installed app opening
   * on its cached account before the probe returns).
   *
   * Most of the app is fine rendering from that copy. Fields whose staleness
   * shows somebody content they may no longer be entitled to — the campus
   * affiliation is the one that matters — read this and wait for the server.
   * Any server-supplied user (adoptUser) clears it.
   */
  const [profileFromCache, setProfileFromCache] = useState(Boolean(heldAccount));

  const loading = authStatus === AUTH_STATUS.INITIALIZING;
  const isLoggedIn = authStatus === AUTH_STATUS.AUTHENTICATED;

  // The backstop for error-report attribution: whatever path changes the
  // account (sign-in, restore, deletion, a server-side sign-out), the reported
  // user follows it. The sign-in/sign-out paths also set it synchronously.
  const monitoredUserId = isLoggedIn ? currentUser?.id : null;
  useEffect(() => {
    if (monitoredUserId) setMonitoringUser(monitoredUserId);
    else clearMonitoringUser();
  }, [monitoredUserId]);

  const lastSyncAtRef = useRef(0);
  const bookmarksHydratedRef = useRef(false);
  const isLoggingOutRef = useRef(false);
  // Bumped whenever a session starts or ends; lets a slow sign-out know a newer
  // session has taken over before it destroys credentials.
  const sessionGenerationRef = useRef(0);
  // Read inside updateProfile without making it a dependency: adding currentUser
  // to that callback's deps would change its identity on every profile change
  // and re-render every consumer of the auth context.
  const currentUserIdRef = useRef(currentUser?.id ?? null);
  const currentUsernameRef = useRef(currentUser?.username ?? null);
  useEffect(() => {
    currentUserIdRef.current = currentUser?.id ?? null;
    currentUsernameRef.current = currentUser?.username ?? null;
  }, [currentUser?.id, currentUser?.username]);

  /**
   * Read by the cross-tab listener, which must not be re-bound every time the
   * status changes — re-binding it mid-sequence is how a tab misses the very
   * event it exists to hear.
   */
  const isLoggedInRef = useRef(false);
  isLoggedInRef.current = isLoggedIn;


  /**
   * Adopts a profile the server has just vouched for.
   *
   * One writer for "this is who is signed in", used by the boot probe, by
   * sign-in and by the end of signup, so the three cannot disagree about what
   * gets written or in what order.
   *
   * `loggedIn` is a local marker, not a credential. It exists so the next boot
   * knows whether it is worth asking the server at all, and so other tabs hear
   * about a sign-in or sign-out through the browser's `storage` event.
   */
  const adoptUser = useCallback((user) => {
    if (!isValidUser(user)) return false;
    // A different account than the one this browser was holding. Nothing
    // belonging to the previous person may survive into this session — not
    // the cached profile, not their saved posts, not their follow lists.
    //
    // Done here and not inside the state updater below: an updater must be pure
    // (React may run it twice, and during render), and clearing the query cache
    // notifies every mounted query, which is a state update in other components.
    // The account this device last held: in memory during a session, or the
    // marker a launch that could not verify the session left behind.
    let previousId = currentUserIdRef.current;
    if (!previousId) {
      try { previousId = localStorage.getItem(PREVIOUS_ACCOUNT_KEY); } catch (_) {}
    }
    try { localStorage.removeItem(PREVIOUS_ACCOUNT_KEY); } catch (_) {}
    if (previousId && previousId !== user.id) {
      // Everything of theirs, persisted keys included (recent searches,
      // follow lists, the catch-up point): before this, only memory and
      // IndexedDB were reset on a switch.
      clearSessionScopedStorage();
      resetClientStateForNewUser(queryClientRef.current);
    }
    currentUserIdRef.current = user.id;
    // A new session supersedes any sign-out still finishing its server call, and
    // post-login redirects apply to signed-out visits again.
    sessionGenerationRef.current += 1;
    allowRedirectIntent();
    try {
      localStorage.setItem('currentUser', JSON.stringify(user));
      localStorage.setItem('loggedIn', 'true');
    } catch (_) {}
    setCurrentUser(user);
    // The same object when nothing in it changed (the app's boot adopts the
    // account it is already showing), so its consumers do not re-render.
    setSession((prev) => {
      const email = user.email || '';
      const same = prev && Object.keys(prev).length === 1
        && prev.user?.id === user.id && prev.user?.email === email;
      return same ? prev : { user: { id: user.id, email } };
    });
    setAuthStatus(AUTH_STATUS.AUTHENTICATED);
    // Callers adopting the device's saved copy mark it again straight after.
    setProfileFromCache(false);
    // Error reports name the account by internal id only — never email or name.
    setMonitoringUser(user.id);
    addBreadcrumb({ category: 'auth', message: 'signed in', level: 'info' });
    return true;
  }, []);

  /**
   * Tears down everything this browser holds for the signed-in user.
   *
   * Local only — it never talks to the server. Callers that mean "end the
   * session" call `logout`, which revokes it server-side first and then calls
   * this.
   */
  const clearLocalSession = useCallback((revocation) => {
    // Synchronously, so a sign-in that follows before the next commit sees no
    // previous account (the reset below has already emptied everything).
    currentUserIdRef.current = null;
    sessionGenerationRef.current += 1;
    const generation = sessionGenerationRef.current;
    // Synchronously, like the id above: an error reported after this must not
    // be attributed to the account that just left.
    clearMonitoringUser();
    addBreadcrumb({ category: 'auth', message: 'signed out', level: 'info' });
    // Only a session that existed can "end"; a failed boot probe is not one.
    const wasSignedIn = isLoggedInRef.current;
    if (wasSignedIn) suppressRedirectIntent();
    setSession(null);
    setCurrentUser(null);
    setAuthStatus(AUTH_STATUS.UNAUTHENTICATED);
    /**
     * Destroys the credentials this tab authenticates with. Not awaited: this
     * runs from state setters and its callers are synchronous, and the
     * in-memory tokens are cleared first inside `forget()`, so nothing can
     * authenticate with them even while the Keychain write is still in flight.
     *
     * When a server-side revocation is still in flight (`logout`), the UI has
     * already moved to signed-out, but the credentials stay until that request
     * settles: it may need to renew an expired access token to be accepted, and
     * a revocation the server refused would leave the session alive there. A
     * sign-in that happens in between bumps the generation, and its new
     * credentials are never the ones forgotten here.
     */
    const forgetCredentials = () => {
      forgetCsrfToken();
      forgetSessionTokens();
    };
    if (typeof revocation?.finally === 'function') {
      void revocation.finally(() => {
        if (sessionGenerationRef.current === generation) forgetCredentials();
      }); // observed here; failures are reported by the caller that created it
    } else {
      forgetCredentials();
    }
    clearSessionScopedStorage();
    const cachesCleared = resetClientStateForNewUser(queryClientRef.current);
    try { localStorage.removeItem(PREVIOUS_ACCOUNT_KEY); } catch (_) {}
    /*
     * Stop this browser/phone receiving the account's pushes: drop the local
     * subscription or FCM token. The server deletes the device row itself
     * when the login is revoked (or already has, on a 401), so this is local
     * only and never blocks sign-out. Loaded lazily: push code is not on the
     * sign-in path.
     */
    if (wasSignedIn) {
      void import('@shared/push/pushRegistration')
        .then((m) => m.forgetThisDevice({ server: false }))
        .catch(() => {});
    }
    // For `logout`, which waits for the device to be empty before it moves on.
    return cachesCleared;
  }, []);

  /**
   * Saved activities, which ride along on any session payload.
   *
   * Extracted because sign-in and session-restore both receive it and must do
   * the same thing with it. Every failure is swallowed on purpose: the caller's
   * question is "is there a session?", and letting a store hydration throw into
   * its catch would answer "no" for a session that is perfectly valid. A
   * sign-out caused by a saved-activities list is not a trade worth making.
   *
   * Saved POSTS used to be hydrated here too, into a store that nothing read.
   * Whether a post is saved comes from the post itself, through
   * `toggleRegistry` in PostActions, and the Saved page reads its own
   * `['bookmarks']` query — so the store was written on every session restore
   * and consulted never. The `else` branch was worse than wasted: on any
   * payload without `postBookmarkIds` it issued a `getBookmarks(50)` request on
   * every cold start to fill it.
   */
  const hydrateSessionMeta = useCallback((res) => {
    try {
      const meta = res?.meta;
      if (meta?.activityBookmarkIds) {
        useSavedActivitiesStore.getState().hydrateFromServer(meta.activityBookmarkIds);
      }
      bookmarksHydratedRef.current = true;
    } catch (e) {
      console.error('Failed to hydrate saved items', e);
    }
  }, []);

  /**
   * Asks the server, once, whether this browser is still signed in.
   *
   * The session's durable half is an HttpOnly cookie, so on a fresh load there
   * is nothing in JavaScript to inspect — the question can only be answered by
   * making a request and seeing whether the cookie authenticates it.
   *
   * A GET, and that matters. This used to POST `/api/auth/sync`, which sits
   * behind the double-submit CSRF check — so restoring a session required the
   * page to read the `mf_csrf` cookie, and a page cannot read a cookie scoped
   * to a different hostname. On every deployment where the API is host-only on
   * its own domain, that read came back empty, the probe was skipped entirely,
   * and a signed-in user was shown the landing page on every reload. A safe
   * method carries no CSRF requirement and works in all of them.
   */
  const restoreSession = useCallback(async () => {
    try {
      let res;
      try {
        res = await authApi.currentSession();
      } catch (err) {
        /**
         * The API does not have this route yet.
         *
         * TRANSITIONAL — remove one release after the backend carrying
         * `GET /api/auth/session` is live everywhere.
         *
         * The app and the API deploy independently: Vercel builds the frontend
         * from a Git push while GitHub Actions builds an image, runs migrations
         * and rolls the container. The backend is the slower of the two, so for
         * a few minutes after a merge the new frontend is talking to the old
         * API — and without this, the boot probe 404s, every reload in that
         * window settles signed-out, and signing in fails outright with "this
         * browser did not keep the session".
         *
         * `sync` is the route this replaced and does the same work. It is a
         * POST, so it needs the CSRF header, which is exactly the dependency
         * the GET was introduced to remove — but by this point the token is
         * either in memory from the login response or readable from the cookie,
         * so it is available when this fallback actually runs.
         */
        if (err?.status !== 404) throw err;
        res = await authApi.syncProfile();
      }
      rememberCsrfToken(res?.csrfToken);
      const user = res?.user || null;
      if (!user) return { outcome: 'signed-out' };

      lastSyncAtRef.current = Date.now();

      hydrateSessionMeta(res);

      return { outcome: 'signed-in', user };
    } catch (err) {
      /**
       * "The server refused me" and "I could not ask the server" are not the
       * same answer, and collapsing them is its own way of signing people out.
       *
       * Only a 401 is authoritative. Everything else — a 429 from a shared
       * campus NAT that has spent its burst budget, a 502 during a deploy, a
       * request that timed out on a train — says nothing about whether the
       * session is valid, and answering "signed out" to any of them logs out a
       * user whose session is perfectly good and whose cookies are still in the
       * browser.
       *
       * This is not ignoring an auth error: a 401 still signs out, immediately
       * and completely. It is refusing to invent one. And it costs nothing in
       * safety, because the cookies are the credential and the server
       * authorizes every request that follows on their own merits — a browser
       * that is wrong about being signed in finds out on its first real call.
       */
      if (err?.status === 401) return { outcome: 'signed-out' };
      console.warn('Could not determine the session; keeping what this browser holds', err);
      return { outcome: 'unknown' };
    }
  }, [hydrateSessionMeta]);

  /**
   * The boot sequence. Runs once, and is the only thing that may leave
   * `initializing`.
   *
   * It is deliberately linear. The version it replaced ran `getSession()` and
   * an `onAuthStateChange` subscription concurrently, each of which cleared
   * `loading` on its own schedule, plus a three-second timer that cleared it
   * whether or not anything had finished. Three writers, no ordering — so the
   * router routinely made its decision on the answer that happened to land
   * first, which on a reload was always "nobody is signed in".
   */
  useEffect(() => {
    let cancelled = false;

    const signedOut = ({ purge = false } = {}) => {
      if (cancelled) return;
      setSession(null);
      setCurrentUser(null);
      setAuthStatus(AUTH_STATUS.UNAUTHENTICATED);
      setProfileFromCache(false);
      /**
       * A session that ended while the app was closed (expired, or revoked from
       * another device) never ran `clearLocalSession`, so the last account's
       * IndexedDB mirrors, cached conversations and session-scoped keys are all
       * still on disk. The next sign-in starts with `currentUserIdRef` null, so
       * `adoptUser` sees no previous account to reset for, and a different
       * person signing in on this device would be seeded from them. Purged
       * here, and only when a previous account is actually recorded: a
       * first-time visitor has nothing to clear.
       *
       * Only when the SERVER said the session is over (`purge`). The other
       * ways here mean "this launch could not tell": on the installed app a
       * Keystore read that fails during a background pre-start lands on the
       * `mayHaveCookieSession()` gate below with the session still valid, and
       * purging there emptied every cache, messages included, for a user who
       * was back in on the next launch.
       */
      let heldAccount = false;
      try {
        heldAccount = localStorage.getItem('currentUser') !== null
          || localStorage.getItem('loggedIn') !== null;
      } catch (_) {}
      if (purge && heldAccount) {
        clearSessionScopedStorage();
        resetClientStateForNewUser(queryClientRef.current);
        // Everything it guarded is gone now.
        try { localStorage.removeItem(PREVIOUS_ACCOUNT_KEY); } catch (_) {}
      } else if (heldAccount) {
        // Kept, because this launch could not tell whether the session is
        // still good. But `currentUser` is about to go, and with it the only
        // record of whose data this is: remember the id, so a DIFFERENT
        // person signing in next is not handed it (adoptUser).
        try {
          const heldId = JSON.parse(localStorage.getItem('currentUser') || 'null')?.id;
          if (heldId) localStorage.setItem(PREVIOUS_ACCOUNT_KEY, String(heldId));
        } catch (_) {}
      }
      try { localStorage.removeItem('currentUser'); } catch (_) {}
      try { localStorage.removeItem('loggedIn'); } catch (_) {}
    };

    /**
     * We could not reach the server, so we do not know.
     *
     * Falls back to the profile this browser already holds, if it holds one.
     * Every request still has to authenticate, so the worst case is an app that
     * renders a shell and then finds out — which is a far better outcome than
     * showing the landing page to somebody who is signed in because their
     * campus network briefly rate-limited the boot.
     */
    const settleUnknown = () => {
      if (cancelled) return;
      let cached = null;
      try {
        const raw = localStorage.getItem('currentUser');
        cached = raw ? JSON.parse(raw) : null;
      } catch (_) {}
      if (isValidUser(cached) && adoptUser(cached)) {
        setProfileFromCache(true);
        return;
      }
      signedOut();
    };

    const settle = (result) => {
      if (cancelled) return;
      if (result?.outcome === 'signed-in' && adoptUser(result.user)) return;
      if (result?.outcome === 'unknown') return settleUnknown();
      // The server answered and there is no session: the one outcome that
      // proves the held account's data no longer belongs on this device.
      signedOut({ purge: true });
    };

    (async () => {
      // A tab opened from a password-recovery link holds a one-time credential
      // that belongs to ResetPasswordPage and to nothing else. The app boots
      // signed out; broadcasting that session here would hand a recovery link
      // the run of every protected route.
      if (isRecoveryPending()) return signedOut();

      if (!isSupabaseConfigured) return signedOut();

      /**
       * Let the client load a credential it keeps itself, before asking whether
       * it has one.
       *
       * On web this resolves immediately to null: the session is a cookie the
       * browser attaches without help, and there is nothing to read. On the
       * installed app it is a Keychain read, and skipping it was a real bug —
       * the gate below ran first, found no cookie because a WebView is never
       * given one, and signed a returning user out on every single launch
       * before their stored session had even been looked at.
       */
      try {
        // Optional call: a session source with nothing to load does not export
        // it. The try/catch is for a credential that cannot be READ — a
        // Keychain entry whose key is gone after a device restore — which is a
        // signed-out user, not a crash. It must not also be swallowing a
        // missing export, which is a wiring bug and should surface as one.
        await whenSessionReady?.();
      } catch (_) {
        /* Unreadable credential: fall through to the gate below. */
      }
      if (cancelled) return;

      // Nothing suggests a session, so do not spend a request being told so.
      // Every first-time arrival and every shared link lands here.
      if (!mayHaveCookieSession()) return signedOut();

      /**
       * The installed app opens on the account it already holds, and checks
       * with the server behind it — the way Instagram, X and Reddit start.
       *
       * The native splash is held until this effect decides, and deciding by
       * asking the server held it for two serial round trips: 2.5–4.5 s
       * measured on a mid-range phone, and past the 5 s backstop on a slow
       * network. Android's own guidance is to hold a splash for LOCAL data
       * only. Both facts used here are local: a refresh token in the Keystore
       * (just read above) and the profile the last session saved.
       *
       * Nothing is trusted that was not before. Every request still has to
       * authenticate, and is held behind the same renewal. This is the path
       * `settleUnknown` already takes when the server cannot be reached; it is
       * just taken first now. If the server refuses the session, the 401 it
       * answers with tears everything down (`auth:unauthorized` →
       * `clearLocalSession`), and so does the probe's own outcome below — a
       * revoked device sees its own cached screen for a moment, then the
       * signed-out app.
       *
       * Installed app only. A browser has no Keystore credential to say a
       * session exists, and a shared machine is where a cached profile must
       * never be shown before the server agrees.
       */
      if (IS_MOBILE_BUILD) {
        // The account the first render is already showing, when there was one
        // (readHeldAccount): the same object, so adopting it changes nothing
        // on screen. Unless it has been replaced since (a sign-in that
        // finished while the Keystore was being read).
        let cached = null;
        try {
          cached = JSON.parse(localStorage.getItem('currentUser') || 'null');
        } catch (_) {}
        const shown = heldAccountRef.current;
        if (shown && cached?.id === shown.id && currentUserIdRef.current === shown.id) {
          cached = shown;
        }
        if (isValidUser(cached) && adoptUser(cached)) {
          setProfileFromCache(true);
          const result = await restoreSession();
          if (cancelled) return;
          if (result?.outcome === 'signed-in') {
            adoptUser(result.user);
          } else if (result?.outcome === 'signed-out') {
            clearLocalSession();
          }
          // 'unknown' (offline, server unreachable): stay on the cached
          // account, exactly as settleUnknown would have.
          return;
        }
      }

      settle(await restoreSession());
    })();

    return () => { cancelled = true; };
  }, [adoptUser, restoreSession, clearLocalSession]);

  /**
   * Tell the launch shell it may lift.
   *
   * The shell is the white screen with the logo that the document paints
   * before any JavaScript runs (see index.html). It used to dismiss itself on
   * React's first frame, which is well before this point — so the app rendered
   * its route gates against an undecided session and showed the landing page
   * for a moment on every authenticated reload.
   *
   * Signalling from here is what makes the sequence honest: the shell covers
   * the whole of `initializing`, and lifts onto whichever app the answer calls
   * for. It is called for BOTH outcomes — an unauthenticated boot has finished
   * initializing just as much as an authenticated one has.
   */
  useEffect(() => {
    if (authStatus === AUTH_STATUS.INITIALIZING) return;
    try {
      window.__meetifyyBoot?.ready?.();
    } catch (_) {
      // The shell is a progressive enhancement; the app renders without it.
    }
  }, [authStatus]);

  /**
   * Another tab signed in, signed out, or switched accounts.
   *
   * `storage` fires only in the tabs that did NOT make the change, which is
   * exactly the set that needs telling. Without it, signing out in one tab left
   * every other tab authenticated against cookies the server had already
   * revoked — and signing in as somebody else left them rendering the previous
   * account's name and data until they happened to be reloaded.
   */
  useEffect(() => {
    const onStorage = (e) => {
      if (e.key !== 'loggedIn' && e.key !== 'currentUser') return;

      let stored = null;
      try {
        const raw = localStorage.getItem('currentUser');
        stored = raw ? JSON.parse(raw) : null;
      } catch (_) {}

      const signedOutElsewhere = !stored || localStorage.getItem('loggedIn') !== 'true';
      if (signedOutElsewhere) {
        if (isLoggedInRef.current) clearLocalSession();
        return;
      }
      if (!isValidUser(stored)) return;
      // A different account now owns this browser, or this tab had none.
      if (stored.id !== currentUserIdRef.current || !isLoggedInRef.current) {
        adoptUser(stored);
      }
    };
    window.addEventListener('storage', onStorage);
    return () => window.removeEventListener('storage', onStorage);
  }, [adoptUser, clearLocalSession]);


  const login = useCallback(async (usernameOrEmail, password) => {
    isLoggingOutRef.current = false;
    if (!isSupabaseConfigured) {
      console.error('Auth provider is not configured for this build.');
      throw new Error(AUTH_UNAVAILABLE);
    }

    // Single server-side login call. The backend resolves username→email
    // internally (the email is never exposed to the client), authenticates via
    // Supabase, rate-limits brute force, records the device, and fires the
    // login-notification email asynchronously.
    const BASE_URL = getBackendUrl();
    const res = await fetch(`${BASE_URL}/api/auth/login`, {
      method: 'POST',
      // Without this the browser discards the Set-Cookie on the response,
      // because the API is a different origin from the app. Login would appear
      // to succeed and leave no session cookie behind, so the next reload would
      // find nothing to recover and drop the user back at the login screen.
      credentials: 'include',
      headers: { 'Content-Type': 'application/json' },
      // The device's zone, so the sign-in email shows the user's own time.
      body: JSON.stringify({ identifier: usernameOrEmail.trim(), password, timezone: Intl.DateTimeFormat().resolvedOptions().timeZone }),
    });

    if (!res.ok) {
      const errBody = await res.json().catch(() => ({}));
      throw new Error(errBody?.message || 'Invalid username/email or password.');
    }

    const body = await res.json().catch(() => null);
    rememberCsrfToken(body?.csrfToken);
    /**
     * The installed app has no cookies to fall back on — a browser refuses to
     * store the SameSite=Strict session cookies inside the WebView — so for
     * that client these tokens ARE the session, and they go straight into the
     * Keychain. Awaited, because a request issued before the write lands would
     * go out unauthenticated. A no-op on web, whose response carries none of
     * them.
     */
    await rememberSessionTokens(body);

    /**
     * No token is installed into the provider client, and that is the fix.
     *
     * This used to take `access_token` and `refresh_token` out of the response
     * and call `supabase.auth.setSession(...)`, which made the provider client
     * the owner of the session: it persisted the pair, started its own refresh
     * ticker, and announced SIGNED_IN, which a second listener elsewhere turned
     * into a profile sync. Three problems came out of that, and all three are
     * gone now that the response carries no tokens at all.
     *
     * The refresh token was in JavaScript, which is the exposure HttpOnly
     * cookies exist to close. The same rotating token was held by this tab AND
     * by the server, so whichever refreshed first retired the other's copy and
     * a later use of the retired one trips Supabase's reuse detection, which
     * revokes every session the account has. And "signed in" was derived from
     * an object that lives in memory, so it was gone on the next reload.
     *
     * The credential is the cookie set on this response.
     */

    /**
     * The RESPONSE confirms the sign-in. Nothing else has to.
     *
     * This used to sign in and then immediately ask the server who it had just
     * signed in as, treating any failure of that second call as a failed
     * login. It is not one: by this point the credentials have been accepted,
     * the session row exists and the cookies are set. A slow phone, a dropped
     * connection or a rate-limited moment in between produced an error on a
     * sign-in that had entirely succeeded — and the message named browser
     * session handling, which is not the user's problem to read about.
     *
     * The server returns the full profile alongside the session now, so one
     * round trip answers both questions and there is no gap between them to
     * lose. The probe is a fallback for an API that predates that, not the
     * normal path.
     */
    let user = isValidUser(body?.user) ? body.user : null;
    if (user) {
      hydrateSessionMeta(body);
    } else {
      const restored = await restoreSession();
      user = restored?.outcome === 'signed-in' ? restored.user : null;
    }

    if (!user) {
      throw new Error('Something went wrong. Please try again.');
    }

    adoptUser(user);
    return true;
  }, [adoptUser, restoreSession, hydrateSessionMeta]);

  const initiateSignup = useCallback(async (userData) => {
    // Checked here even though this step no longer talks to Supabase itself.
    // The very next step does — `verifySignupOtp` is what mints the browser's
    // session — so creating an account that can never be verified in this
    // build would be worse than refusing at the start.
    if (!isSupabaseConfigured) {
      console.error('Auth provider is not configured for this build.');
      throw new Error(AUTH_UNAVAILABLE);
    }

    if (!userData.email || !userData.email.trim()) {
      throw new Error('Email is required to sign up. Please check your details.');
    }
    if (!userData.birthday) {
      throw new Error('Date of birth is required.');
    }
    if (!userData.password) {
      throw new Error('Password is required.');
    }

    const computedDisplayName = userData.displayName || userData.name || (
      userData.firstName
        ? `${userData.firstName} ${userData.lastName || ''}`.trim()
        : userData.username
    );

    /*
     * This one call is the whole of the "Next" button on the password step.
     *
     * It goes to OUR API, not straight to Supabase Auth. It used to go direct,
     * which meant the request passed through nothing of ours and could not be
     * metered: signup sends mail, and every message it sends draws on the same
     * shared per-project Supabase budget as every OTP in the app, so an
     * unmetered signup endpoint is a way to stop every other student receiving
     * their confirmation code. The backend enforces a per-IP and a per-address
     * budget before it forwards anything.
     *
     * The project has `mailer_autoconfirm: false`, which means the confirmation
     * email is sent as part of THIS request rather than after it. The call
     * therefore waits on the mail provider, and a provider that is slow or
     * failing shows up here as a slow or failed signup, not as a mail problem.
     * That is why it is given a deadline below instead of waiting on the
     * browser's own, which is minutes long.
     *
     * No session comes back and none should: the account is created
     * unconfirmed, and the browser gets its session from `verifyOtp` once the
     * emailed code is entered.
     */
    const signupBody = {
      email: userData.email.trim().toLowerCase(),
      password: userData.password,
      displayName: computedDisplayName,
      username: userData.username,
      birthday: userData.birthday,
      firstName: userData.firstName,
      lastName: userData.lastName,
      // Academic info is NOT sent to Supabase user_metadata: Prisma is the
      // source of truth for it, and metadata is writable by the user it
      // belongs to, so a copy there could disagree with the validated
      // record. The backend drops anything else this object carries.
      ...(userData.gender ? { gender: userData.gender } : {}),
    };
    try {
      try {
        await withTimeout(apiClient.post('/api/auth/signup', signupBody), SIGNUP_TIMEOUT_MS);
      } catch (err) {
        /*
         * TRANSITIONAL. An API that predates `gender` rejects the unknown
         * property outright (the validation pipe forbids non-whitelisted
         * fields), and the frontend can deploy before it. Retry once without
         * it: gender is also sent with the profile sync after verification,
         * and the completion prompt asks again if it never lands.
         */
        const message = Array.isArray(err?.message) ? err.message.join(' ') : String(err?.message || '');
        if (err?.status === 400 && signupBody.gender && /gender/i.test(message)) {
          const { gender: _dropped, ...withoutGender } = signupBody;
          await withTimeout(apiClient.post('/api/auth/signup', withoutGender), SIGNUP_TIMEOUT_MS);
        } else {
          throw err;
        }
      }
    } catch (err) {
      /*
       * An error carrying a status reached the server and came back — a weak
       * password, an address already part-way through signup (409), a spent
       * rate-limit budget (429). Its message is the useful one and is passed
       * through untouched.
       *
       * An error without one never produced a response at all: blocked,
       * offline, or timed out. The browser reports those as a bare "Failed to
       * fetch", which tells the user nothing and sends whoever reads the bug
       * report looking at the wrong system.
       */
      if (err?.status) {
        throw new Error(err.message || 'Signup failed. Please try again.');
      }

      const host = signupHost();
      logNetworkFailure('signup', err, { host, step: 'POST /api/auth/signup' });
      const explained = describeNetworkError(err, {
        host,
        action: 'create your account',
      });
      throw new Error(explained || err?.message || 'Signup failed. Please try again.');
    }

    // We don't log them in yet — they must verify OTP first.
    return true;
  }, []);

  /**
   * Re-send the signup confirmation code.
   *
   * Proxied for the same reason signup itself is, and metered by the same two
   * budgets: this is the other button on the code screen that sends mail, and
   * leaving it direct would have left the cheaper of the two paths open.
   */
  const resendSignupOtp = useCallback(async (email) => {
    try {
      await apiClient.post('/api/auth/signup/resend', { email });
    } catch (err) {
      if (err?.status) {
        throw new Error(err.message || 'Failed to resend code. Please try again.');
      }
      const host = signupHost();
      logNetworkFailure('signup-resend', err, {
        host,
        step: 'POST /api/auth/signup/resend',
      });
      const explained = describeNetworkError(err, {
        host,
        action: 'send your code',
      });
      throw new Error(explained || err?.message || 'Failed to resend code. Please try again.');
    }
    return true;
  }, []);

  const verifySignupOtp = useCallback(async (email, token, signupData = {}) => {
    if (!isSupabaseConfigured) {
      console.error('Auth provider is not configured for this build.');
      throw new Error(AUTH_UNAVAILABLE);
    }

    const { data, error } = await supabase.auth.verifyOtp({
      email,
      token,
      type: 'signup'
    });

    if (error) {
      const msg = typeof error.message === 'string' && error.message.trim() !== '' && error.message !== '{}'
        ? error.message
        : (error.error_description || error.msg || 'Invalid verification code.');
      throw new Error(msg);
    }

    if (data.session) {
      const user = data.user;
      const username = typeof signupData === 'string' ? signupData : (signupData.username || user.user_metadata?.username);
      const payloadObj = typeof signupData === 'object' && signupData !== null ? signupData : { username };
      const displayName = payloadObj.displayName || (payloadObj.firstName
        ? `${payloadObj.firstName} ${payloadObj.lastName || ''}`.trim()
        : (user.user_metadata?.displayName || username));

      let profile = {
        id: user.id,
        email: user.email,
        username: username,
        displayName: displayName,
        role: 'Student',
      };

      // Clear stale signup session data — the OTP is now used and should not be replayable
      sessionStorage.removeItem('meetifyy_signup_data');

      /**
       * The credential for the two handover calls below, passed to each
       * explicitly.
       *
       * They used to rely on the platform's session source to have picked this
       * session up by itself. The web source did, through its provider
       * subscription; the installed app's source cannot — it only holds tokens
       * it is handed — so on the app both calls went out with no credential at
       * all. The account was verified at the provider and never created here,
       * and every later sign-in to it failed.
       */
      const handoverToken = data.session.access_token;

      // Immediately persist gathered profile details to backend database.
      // The backend syncProfile gate will allow this because email_confirmed_at
      // is now set (Supabase marks it on successful OTP verification).
      //
      // This still travels on the bearer token: the cookies do not exist yet,
      // and creating them is the next step.
      try {
        const { password, ...safeData } = payloadObj;
        const response = await usersApi.updateProfile({
          ...safeData,
          displayName,
          username,
        }, { bearer: handoverToken });
        const syncedUser = response?.user || response;
        if (syncedUser) profile = { ...profile, ...syncedUser };
      } catch (err) {
        console.error('Failed to sync profile immediately on OTP verification', err);
      }

      /**
       * Hand the provider session to the server, and stop holding it here.
       *
       * Signup is the only flow left that mints a session in the browser —
       * `verifyOtp` is what confirms the emailed code, and it answers with one.
       * Before this call existed, that session simply stayed in the tab: a new
       * account had no cookies, no row in its own device list, nothing that
       * "sign out this device" could act on, and was signed out by its first
       * reload. Its refresh token also stayed in JavaScript for as long as the
       * tab was open.
       *
       * Adopting it converts it into the same cookie session every other signed
       * -in browser has. The local sign-out immediately afterwards is scoped to
       * this device only — the account's provider session must survive, because
       * the server is now the one using it.
       */
      let adopted = null;
      try {
        // With the password just typed, so it replaces any set by someone who
        // signed up with this address earlier.
        const adopt = (password) => authApi.adoptSession(data.session.refresh_token, { bearer: handoverToken, password });
        adopted = await adopt(payloadObj.password).catch((err) => {
          // TRANSITIONAL: an API from before this field refuses it unread.
          if (err?.status === 400 && /password should not exist/i.test(String(err.message))) return adopt();
          throw err;
        });
        rememberCsrfToken(adopted?.csrfToken);
        await rememberSessionTokens(adopted);
        if (adopted?.user) profile = { ...profile, ...adopted.user };
      } catch (err) {
        adopted = null;
        console.error('Failed to establish a session after verification', err);
      } finally {
        // Not `signOut()`: every scope of it ends the session at the provider,
        // including the one just handed to the server. See forgetProviderSession.
        forgetProviderSession();
      }

      /**
       * No session, so not signed in.
       *
       * This used to mark the user signed in regardless. With no session behind
       * it, the next step's first authenticated request came back 401, the
       * refresh found nothing to renew, and the app tore the "session" down —
       * which, pressing Create Account on the last step, threw the user back to
       * the opening screen with no explanation.
       *
       * The address IS verified, and signing in provisions the account (the
       * server creates the profile before the session), so that is the way on.
       */
      if (!adopted) {
        throw new Error(
          'Your email is verified, but we could not sign you in. Please sign in with your email and password.',
        );
      }

      adoptUser(profile);
    }

    return true;
  }, [adoptUser]);

  /**
   * Finishes account setup: marks the profile complete and sends the welcome
   * email.
   *
   * Called from the last signup step. It used to be called from the onboarding
   * screen, which was the only thing that ever set `profileCompleted` or
   * triggered the welcome email — so with that screen gone this moved to the
   * end of signup rather than being deleted with it, or new accounts would stay
   * flagged incomplete forever and nobody would be welcomed.
   */
  const completeSignup = useCallback(async (updatedData = {}) => {
    try {
      const { password, ...safeData } = updatedData;
      const response = await usersApi.updateProfile({ ...safeData, profileCompleted: true });
      const syncedUser = response?.user || response;
      if (!syncedUser) return false;

      // Kept out of the state updater below: an updater has to be pure, and
      // React may run it twice, which sent the welcome email twice.
      // `PATCH /me` does not echo the address, so take it from the user this
      // tab adopted at verification.
      let known = null;
      try { known = JSON.parse(localStorage.getItem('currentUser') || 'null'); } catch (_) {}
      const email = syncedUser.email || known?.email;
      const name = syncedUser.displayName || known?.displayName || syncedUser.username;
      if (email && name) {
        apiClient.post('/api/auth/events/welcome', { email, name })
          .catch((err) => console.error('Failed to trigger the welcome email', err));
      }

      setCurrentUser(prev => {
        const updated = { ...prev, ...syncedUser, profileCompleted: true };
        delete updated.password;
        try { localStorage.setItem('currentUser', JSON.stringify(updated)); } catch (_) {}
        return updated;
      });
      return true;
    } catch (e) {
      console.error(e);
      return false;
    }
  }, []);

  const updateProfile = useCallback(async (updatedData) => {
    const userId = currentUserIdRef.current;
    const username = currentUsernameRef.current;

    /**
     * What the optimistic write below is about to overwrite.
     *
     * The write reaches `localStorage` and dozens of cached payloads, so a save
     * that then fails used to leave the browser showing a change the server
     * never received — and showing it across reloads, because it had been
     * persisted locally. An avatar picked while the network was down looked
     * applied to its owner and to nobody else, including on their own posts,
     * which read the server's copy.
     */
    /**
     * A synchronous snapshot of what the optimistic write is about to replace.
     *
     * Read from storage rather than captured from `currentUser` or from inside
     * the state updater: the closure can hold an older render, and React does
     * not run a functional update synchronously — the updater had not fired yet
     * by the time a failed request reached the catch, so there was nothing to
     * restore. This is the same string the optimistic write overwrites, read
     * before it happens.
     */
    let rollbackRaw = null;
    try {
      rollbackRaw = localStorage.getItem('currentUser');
    } catch (_) {
      // Storage unavailable; the optimistic write below will not have persisted
      // anything either, so there is nothing to put back.
    }
    const rollbackUser = (() => {
      try {
        return rollbackRaw ? JSON.parse(rollbackRaw) : null;
      } catch (_) {
        return null;
      }
    })();
    const rollbackMedia = {
      avatar: rollbackUser?.avatar,
      cover: rollbackUser?.cover,
      displayName: rollbackUser?.displayName,
    };

    // Avatar/cover live denormalised inside dozens of cached payloads (post
    // authors, comment authors, chat participants, search hits, directory
    // cards). Patch them all up front so the new image is on screen at the next
    // paint rather than whenever each query happens to refetch.
    if (userId && (updatedData?.avatar !== undefined || updatedData?.cover !== undefined || updatedData?.displayName !== undefined)) {
      propagateUserMedia(queryClient, {
        userId,
        username,
        ...(updatedData.avatar !== undefined ? { avatar: updatedData.avatar } : {}),
        ...(updatedData.cover !== undefined ? { cover: updatedData.cover } : {}),
        ...(updatedData.displayName !== undefined ? { displayName: updatedData.displayName } : {}),
      });
    }

    setCurrentUser(prev => {
      if (!prev) return prev;
      const newAvatar = updatedData.avatar !== undefined ? updatedData.avatar : (updatedData.avatarUrl !== undefined ? updatedData.avatarUrl : prev.avatar);
      const updated = {
        ...prev,
        ...updatedData,
        avatar: newAvatar,
        avatarUrl: newAvatar,
      };
      delete updated.password;
      localStorage.setItem('currentUser', JSON.stringify(updated));
      return updated;
    });

    try {
      const response = await usersApi.updateProfile(updatedData);
      const syncedUser = response?.user || response;
      if (syncedUser) {
        // Reconcile against what the server actually stored, in case it
        // normalised or rejected the key we optimistically applied.
        if (userId && (syncedUser.avatar !== undefined || syncedUser.cover !== undefined || syncedUser.displayName !== undefined)) {
          propagateUserMedia(queryClient, {
            userId,
            username: syncedUser.username || username,
            ...(syncedUser.avatar !== undefined ? { avatar: syncedUser.avatar } : {}),
            ...(syncedUser.cover !== undefined ? { cover: syncedUser.cover } : {}),
            ...(syncedUser.displayName !== undefined ? { displayName: syncedUser.displayName } : {}),
          });
        }
        setCurrentUser(prev => {
          const newAvatar = syncedUser.avatar !== undefined ? syncedUser.avatar : prev.avatar;
          const updated = {
            ...prev,
            ...syncedUser,
            avatar: newAvatar,
            avatarUrl: newAvatar,
          };
          delete updated.password;
          localStorage.setItem('currentUser', JSON.stringify(updated));
          return updated;
        });
      }
      return true;
    } catch (e) {
      // Put back what was on screen before, so local state matches what the
      // server actually holds rather than a change it refused.
      if (rollbackUser) {
        // Restored through the updater queue, not before it. The optimistic
        // write persists to storage from inside its own updater, which React
        // runs whenever it next renders — writing the old value here directly
        // put it back before that updater had run, and the optimistic one then
        // overwrote it again.
        setCurrentUser(() => {
          try {
            localStorage.setItem('currentUser', rollbackRaw);
          } catch (_) {
            // Storage failure is not worth masking the save error below.
          }
          return rollbackUser;
        });
      }
      if (userId) {
        propagateUserMedia(queryClient, {
          userId,
          username,
          ...(rollbackMedia.avatar !== undefined ? { avatar: rollbackMedia.avatar } : {}),
          ...(rollbackMedia.cover !== undefined ? { cover: rollbackMedia.cover } : {}),
          ...(rollbackMedia.displayName !== undefined
            ? { displayName: rollbackMedia.displayName }
            : {}),
        });
      }
      // Rethrown rather than returned as `false`: every caller already wraps
      // this in a `.catch()` or a try/catch that shows the user the save
      // failed, and none of them could ever fire while this resolved. The
      // avatar picker in particular reported "Avatar updated" on a save that
      // had not happened.
      console.error(e);
      throw e;
    }
  }, [queryClient]);

  const updateSettings = useCallback(async (settingsData) => {
    let before = null;
    setCurrentUser(prev => {
      if (!prev) return prev;
      before = { ...(prev.settings || {}), ...(prev.preferences || {}) };
      const mergedSettings = {
        ...(prev?.settings || {}),
        ...(prev?.preferences || {}),
        ...settingsData
      };
      const updated = {
        ...prev,
        settings: mergedSettings,
        preferences: mergedSettings
      };
      localStorage.setItem('currentUser', JSON.stringify(updated));
      return updated;
    });

    try {
      const res = await usersApi.updateSettings(settingsData);
      const { id, userId, createdAt, updatedAt, ...cleanRes } = (res && typeof res === 'object') ? res : {};
      setCurrentUser(prev => {
        // Signed out while it was saving.
        if (!prev) return prev;
        const mergedSettings = {
          ...(prev?.settings || {}),
          ...(prev?.preferences || {}),
          ...cleanRes,
          ...settingsData
        };
        const updated = {
          ...prev,
          settings: mergedSettings,
          preferences: mergedSettings
        };
        localStorage.setItem('currentUser', JSON.stringify(updated));
        return updated;
      });
      return true;
    } catch (e) {
      console.error('Failed to update settings in AuthContext:', e);
      // Put back what was saved, except where a newer change has replaced it.
      setCurrentUser(prev => {
        if (!prev || !before) return prev;
        const settings = { ...(prev.settings || {}), ...(prev.preferences || {}) };
        for (const key of Object.keys(settingsData)) {
          if (settings[key] === settingsData[key]) settings[key] = before[key];
        }
        const updated = { ...prev, settings, preferences: settings };
        localStorage.setItem('currentUser', JSON.stringify(updated));
        return updated;
      });
      return false;
    }
  }, []);

  const updateCurrentUser = useCallback((user) => {
    if (user === null) {
      setCurrentUser(null);
      localStorage.removeItem('currentUser');
      return;
    }
    if (isValidUser(user)) {
      const safeAvatar = user.avatar || user.avatarUrl;
      const safeUser = {
        ...user,
        avatar: safeAvatar,
        avatarUrl: safeAvatar,
      };
      delete safeUser.password;
      setCurrentUser(safeUser);
      localStorage.setItem('currentUser', JSON.stringify(safeUser));
    } else {
      console.warn('updateCurrentUser received invalid user object, ignoring update:', user);
    }
  }, []);

  /**
   * Re-reads the signed-in user from the server and adopts it.
   *
   * For state that changes out of band and that the app has to stop guessing
   * at — a campus route refusing with `campus_affiliation_required` means the
   * cached `campusAffiliation` is stale. Never signs anyone out: a refusal or a
   * network failure leaves the current user as it is.
   */
  const refreshCurrentUser = useCallback(async () => {
    const result = await restoreSession();
    if (
      result?.outcome === 'signed-in' &&
      result.user &&
      currentUserIdRef.current &&
      result.user.id === currentUserIdRef.current
    ) {
      adoptUser(result.user);
      return result.user;
    }
    return null;
  }, [restoreSession, adoptUser]);

  /**
   * The boot could not reach the server, so the user on screen is the saved
   * copy. Ask again when the device comes back online or the page is looked at
   * again, so whatever waits for confirmation (Campus) does not wait forever.
   * Never signs anyone out: refreshCurrentUser leaves the user alone on any
   * answer but a matching one.
   */
  useEffect(() => {
    if (!profileFromCache || typeof window === 'undefined') return undefined;
    let last = 0;
    const retry = () => {
      if (typeof document !== 'undefined' && document.visibilityState === 'hidden') return;
      const now = Date.now();
      if (now - last < 5000) return;
      last = now;
      void Promise.resolve(refreshCurrentUser()).catch(() => {});
    };
    window.addEventListener('online', retry);
    document.addEventListener('visibilitychange', retry);
    return () => {
      window.removeEventListener('online', retry);
      document.removeEventListener('visibilitychange', retry);
    };
  }, [profileFromCache, refreshCurrentUser]);

  const changePassword = useCallback(async (currentPassword, newPassword) => {
    if (!isSupabaseConfigured) {
      console.error('Auth provider is not configured for this build.');
      throw new Error(AUTH_UNAVAILABLE);
    }

    // No email precondition here any more. It was required back when this
    // verified the current password with `signInWithPassword`, which needed an
    // address to sign in with. Verification is now a server call that reads the
    // caller's identity from their token, so demanding a client-side copy only
    // refused the password change outright — with "User email not found" — for
    // an account whose cached profile happened not to carry one.
    if (currentPassword === newPassword) {
      const err = new Error('New password must be different from current password.');
      err.code = 'PASSWORD_REUSE';
      throw err;
    }

    /**
     * One server call: verify, change, and sign every other device out.
     *
     * This used to be three client-side steps — verify, `supabase.auth
     * .updateUser`, then `signOut({ scope: 'others' })`. The middle one broke
     * when the session moved out of localStorage: the provider's client keeps
     * its session in memory, so after any reload there was nothing for it to
     * update with, and the change failed on a form that had already reported
     * success.
     *
     * Server-side it also gets what the client version never had — the current
     * password checked against a per-user budget rather than trusted, and the
     * revocation performed as part of the change rather than as a follow-up
     * call that could be skipped or fail on its own.
     */
    try {
      await apiClient.post('/api/auth/change-password', {
        currentPassword,
        newPassword,
      });
    } catch (err) {
      // A spent budget carries its own wait and is the one failure the user can
      // act on, so it passes through unflattened.
      if (err?.status === 429) throw err;
      if (err?.status === 401) {
        const wrong = new Error('Incorrect current password.');
        wrong.code = 'WRONG_CURRENT_PASSWORD';
        throw wrong;
      }
      throw new Error(err?.message || "Couldn't update your password.");
    }

    // Nothing to adopt afterwards.
    //
    // The old flow had to re-read the session because `updateUser` rotated it
    // and announced a USER_UPDATED that onAuthStateChange deliberately drops,
    // leaving `session` on the pre-change token — which the realtime socket
    // keys on, so it held a superseded token until the next refresh. The change
    // no longer happens in the browser, so no rotation happens here and the
    // session this device holds is the one it keeps.

    // 5. Send "Password Changed" security notification email.
    //    Fire-and-forget — the password is already changed, so don't make the
    //    user wait on an email round-trip before the success UI shows.
    apiClient.post('/api/auth/events/password-changed', {
      // Omitted rather than sent empty when we do not have one: the server then
      // resolves the recipient from the verified token, which is the address
      // that actually owns the account.
      ...(currentUser?.email ? { email: currentUser.email } : {}),
      name: currentUser?.displayName || 'User',
      timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      device: navigator.userAgent,
    }).catch(() => {
      // Non-fatal — password was still changed. Email failure must not surface
      // as a password-change error to the user.
    });

    return true;
  }, [currentUser]);

  /**
   * Ends the session — on the server first, then here.
   *
   * The server call is the part that was missing, and its absence was not a
   * cosmetic gap. Signing out cleared React state and some `localStorage` keys
   * and stopped there: the session row stayed live, and the HttpOnly cookies
   * stayed in the browser, because only the server can clear a cookie it set
   * with those attributes. The next reload found those cookies, asked the
   * server who they belonged to, and was told — correctly — that they belonged
   * to the person who had just signed out. On a shared machine that is the next
   * person inheriting an account, and no amount of clearing on this side could
   * have prevented it.
   *
   * Local teardown happens whether or not the call succeeds. A user who has
   * asked to be signed out is signed out of this browser regardless; if the
   * request failed, the cookies that remain are the ones the next boot will
   * discover are revoked.
   *
   * `signOut({ scope: 'local' })`, never the default global scope. The provider
   * session belongs to the server now, and other devices have their own rows in
   * the session table — ending one device's session here must not end theirs.
   */
  const logout = useCallback(async () => {
    // One sign-out at a time: a second tap while the cover is up does nothing.
    if (isLoggingOutRef.current) return;
    isLoggingOutRef.current = true;
    /*
     * Signing out, in the order it is seen:
     *
     * 1. A "Logging out" cover goes up over the page (shared/lib/signOutFlow).
     *    Everything below happens under it, so the signed-in page never
     *    re-renders without its user in front of anyone, and no blank frame
     *    shows while the signed-out screen loads.
     * 2. The session is ended here at once — the UI does not wait for the
     *    server to agree — and every cache this account filled is emptied:
     *    the query cache, IndexedDB (feed, messages, drafts, draft photos),
     *    the service worker's API and image caches, signed media URLs, and
     *    this tab's sessionStorage. Unlike before, the cover waits for those
     *    to finish (capped, so a stuck one cannot hold it), so the account
     *    is really gone from the device when the next screen appears.
     * 3. SignOutOverlay goes to the landing page (website) or the login
     *    screen (app) and lifts the cover once that screen has painted.
     *
     * The revocation request is started before the teardown so it is built
     * with the credentials still in hand. `signOut({ scope: 'local' })`, never
     * the default global scope: other devices have their own sessions.
     */
    try {
      await beginSignOut();
      // Offline too: the app parks the sign-out and sends it once it can
      // (authApi.logoutSession in shared/api/apiClient.js). The teardown below
      // never waits on the network.
      const revocation = authApi.logoutSession().catch((e) => {
        console.error('Server sign-out failed; this browser is signed out anyway', e);
      });
      const cachesCleared = clearLocalSession(revocation);
      // Per-tab state of the account that left (scroll positions, signup and
      // recovery flags, API failover): none of it belongs to the next person.
      try { sessionStorage.clear(); } catch (_) { /* storage disabled */ }
      const providerSignOut = isSupabaseConfigured
        ? supabase.auth.signOut({ scope: 'local' }).catch((e) => {
            console.error('Supabase signOut error', e);
          })
        : Promise.resolve();
      await Promise.race([
        Promise.allSettled([cachesCleared, revocation, providerSignOut]),
        new Promise((resolve) => { setTimeout(resolve, SIGN_OUT_WAIT_CAP_MS); }),
      ]);
    } finally {
      signOutCleared(IS_MOBILE_BUILD ? '/login' : '/');
      isLoggingOutRef.current = false;
    }
  }, [clearLocalSession]);

  /**
   * The API client has established that the session is over.
   *
   * Local teardown only. It used to call `logout()`, which now posts to the
   * server — and posting a sign-out with credentials the server has already
   * refused is a guaranteed second failure, on the way to doing exactly what
   * this does. The server has already cleared what it could on the response
   * that produced the 401.
   */
  useEffect(() => {
    const handleUnauthorized = () => {
      if (isLoggedInRef.current) clearLocalSession();
    };
    window.addEventListener('auth:unauthorized', handleUnauthorized);
    return () => {
      window.removeEventListener('auth:unauthorized', handleUnauthorized);
    };
  }, [clearLocalSession]);

  const username = currentUser?.username || '';
  const initial = username ? username.charAt(0).toUpperCase() : '?';
  const displayName = currentUser?.displayName || '';
  const collegeName = getCollegeName(currentUser);

  /**
   * Memoised because `useAuth()` is read almost everywhere — every post card,
   * every comment node, the header, the sidebar.
   *
   * This used to be an object literal, so it was a new value on every render of
   * this provider, and a context value changing re-renders every consumer
   * whether or not the part it reads has moved. React.memo cannot stop that: a
   * context read is not a prop. The provider sits above the whole app, so any
   * state it holds — a session refresh, a settings save — cascaded into the
   * entire tree.
   *
   * Every callback below is already `useCallback`-stable, so in practice this
   * value now changes only when the session or the user actually changes.
   */
  const value = useMemo(() => ({
    isLoggedIn,
    session,
    /**
     * `initializing` | `authenticated` | `unauthenticated`.
     *
     * Read this, not `loading`, when the question is "may I route yet?".
     * `loading` is kept as the derived boolean it always was so existing
     * consumers keep working, but it cannot express the difference between
     * "still deciding" and "decided: nobody", and that difference is the whole
     * bug it was part of.
     */
    authStatus,
    loading,
    currentUser,
    username,
    displayName,
    initial,
    collegeName,
    login,
    initiateSignup,
    resendSignupOtp,
    verifySignupOtp,
    completeSignup,
    updateProfile,
    updateSettings,
    updateCurrentUser,
    refreshCurrentUser,
    profileFromCache,
    changePassword,
    logout,
    isSupabaseConfigured,
  }), [
    isLoggedIn, session, authStatus, loading, currentUser, username, displayName, initial,
    collegeName, login, initiateSignup, resendSignupOtp, verifySignupOtp,
    completeSignup, updateProfile, updateSettings, updateCurrentUser,
    refreshCurrentUser, profileFromCache, changePassword, logout,
  ]);

  return (
    <AuthContext.Provider value={value}>
      {children}
    </AuthContext.Provider>
  );
}

/**
 * The answer when there is no provider above — a frozen module constant, not a
 * fresh literal per call. Returning a new object each time made every consumer
 * outside a provider (tests, isolated previews, the public shell) see a
 * "changed" value on every render.
 */
const NO_AUTH = Object.freeze({
  isLoggedIn: false,
  session: null,
  authStatus: AUTH_STATUS.UNAUTHENTICATED,
  loading: false,
  currentUser: null,
  username: '',
  displayName: '',
  initial: '?',
  collegeName: '',
  login: async () => {},
  initiateSignup: async () => {},
  resendSignupOtp: async () => {},
  verifySignupOtp: async () => {},
  completeSignup: async () => {},
  updateProfile: async () => {},
  updateSettings: async () => {},
  updateCurrentUser: () => {},
  refreshCurrentUser: async () => null,
  profileFromCache: false,
  changePassword: async () => {},
  logout: async () => {},
  isSupabaseConfigured: true,
});

export function useAuth() {
  return useContext(AuthContext) ?? NO_AUTH;
}
