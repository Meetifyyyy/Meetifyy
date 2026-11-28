import {
  createContext, useContext, useState, useEffect, useCallback, useRef, useMemo,
} from 'react';
import { useQueryClient } from '@tanstack/react-query';
import { useAuth } from '@shared/context/AuthContext';
import { getCollegeName } from '@shared/utils/user';
import { showToast } from '@shared/utils/toast';
import { instantMatchApi, messagesApi } from '@shared/api/apiClient';
import { idbDeleteConversationMessages } from '@features/messages/shared/utils/idbMessages';

import matchSocketClient from '../utils/matchSocketClient';
import { evaluateUnread } from '../utils/unreadRules';
import { useInstantMatchChatState } from '../hooks/useInstantMatchChatState';
import {
  MATCH_ACTIVITIES,
  TIME_PREFERENCES,
  CAMPUS_AREAS,
  ACTIVITY_DETAILS_CONFIG,
  OPTIONAL_DETAIL_MAX,
  STEP_PEOPLE, STEP_ACTIVITY, STEP_TIME, STEP_DETAILS, STEP_LOCATION, STEP_SEARCHING,
} from '../constants/matchConstants';

/** Exported so the DEV-only preview route can drive the UI with fixed state.
 *  Application code should always go through `useInstantMatch`. */
export const InstantMatchContext = createContext(null);

/**
 * Live queue counts, deliberately kept out of the main context value.
 *
 * The server pushes `queue:stats` whenever ANYONE on the platform joins,
 * cancels, matches or expires — so on a busy evening this changes several times
 * a second, for reasons that have nothing to do with this user. It used to sit
 * in the one big context object, which meant every consumer woke with it,
 * including the launcher parked over the Home feed: strangers queueing for
 * coffee re-rendered a button on someone else's timeline.
 *
 * Only two places actually read these numbers — the searching screen's metrics
 * and the launcher's count badge — and both now subscribe here instead.
 */
const InstantMatchQueueContext = createContext(null);

/** See the listener in InstantMatchProvider. Dispatch it to open the chat. */
export const INSTANT_MATCH_OPEN_CHAT_EVENT = 'instant-match:open-chat';

/** Ask the Instant Match provider to open its chat overlay, from anywhere. */
export function requestOpenInstantMatchChat() {
  if (typeof window === 'undefined') return;
  try {
    const savedUser = localStorage.getItem('currentUser');
    if (savedUser) {
      const parsed = JSON.parse(savedUser);
      if (parsed?.verificationStatus !== 'VERIFIED') return;
    } else {
      return;
    }
  } catch (_) {
    return;
  }
  window.dispatchEvent(new CustomEvent(INSTANT_MATCH_OPEN_CHAT_EVENT));
}

/**
 * Whether this user sent the request now waiting on the other side. Read from
 * `requestSent`; a server without it only sent `awaitingOther`, which was set
 * for both a sent request and an accepted match (so the label could be wrong,
 * but never the state).
 */
export function isRequestSent(match) {
  if (!match) return false;
  if (typeof match.requestSent === 'boolean') return match.requestSent;
  return Boolean(match.awaitingOther);
}

/**
 * The other side has accepted and this person is the one being waited for
 * (IM-26). A request card already says the other person wants this, so it is
 * not repeated there.
 */
export function isPartnerIn(match) {
  return Boolean(match?.partnerAccepted) && !match.requested && !isRequestSent(match);
}

/** The label on the match card's tag. */
export function matchTagLabel(match) {
  if (isRequestSent(match)) return 'Request sent';
  if (match?.requested) return 'Match request';
  if (isPartnerIn(match)) return 'They\'re in';
  return 'Match found';
}

/**
 * Client status. The server is authoritative for everything that outlives a
 * render — this only tracks what the user is currently looking at.
 *
 *   idle        nothing in flight
 *   searching   queued on the server, waiting for a partner
 *   match_found a live match is on screen, awaiting a response
 *   waiting     we accepted; the other side has not answered yet
 *   timed_out   our countdown emptied; the server is about to reconcile
 *   matched     both accepted; the chat is opening
 */
const initialFormData = {
  activity: '',
  timePreference: '',
  optionalDetail: '',
  location: { area: '', gps: null },
};

// `count` is everyone on Instant Match right now; `sameActivity` is the
// subset searching for the same thing as this user.
const initialStats = { count: 0, sameActivity: 0, avgWaitSecs: 0 };

/** After "Time's up", ask the server if its expiry push has not arrived by
 *  then (its sweep runs every 10 s). */
const TIMED_OUT_RESYNC_MS = 12_000;

/** Read receipts for messages landing in an open chat are sent at most this
 *  often, as one request for the burst. */
const READ_RECEIPT_DEBOUNCE_MS = 1_000;

const pageVisible = () =>
  typeof document === 'undefined' || document.visibilityState !== 'hidden';

/** Client-side mirror of the server's validation. Catches mistakes before a
 *  round trip; the backend re-checks everything regardless. */
export function validateRequest(formData) {
  if (!MATCH_ACTIVITIES.some((a) => a.id === formData.activity)) {
    return { valid: false, step: STEP_ACTIVITY, message: 'Pick an activity to continue' };
  }
  if (!TIME_PREFERENCES.some((t) => t.id === formData.timePreference)) {
    return { valid: false, step: STEP_TIME, message: 'Pick when you want to meet' };
  }
  const needsDetail = Boolean(ACTIVITY_DETAILS_CONFIG[formData.activity]);
  if (needsDetail && formData.optionalDetail.length > OPTIONAL_DETAIL_MAX) {
    return { valid: false, step: STEP_DETAILS, message: 'That detail is a little too long' };
  }
  const area = formData.location?.area;
  if (area && !CAMPUS_AREAS.some((a) => a.id === area)) {
    return { valid: false, step: STEP_LOCATION, message: 'Pick a campus area from the list' };
  }
  return { valid: true };
}

export function InstantMatchProvider({ children }) {
  const { currentUser } = useAuth();
  const queryClient = useQueryClient();
  const isVerified = currentUser?.verificationStatus === 'VERIFIED';

  const [sheetOpen, setSheetOpen] = useState(false);
  // Instant Match opens on the roster of people searching right now, not on
  // the first question. Every path that returns a user to "the beginning"
  // therefore lands here too, so the entry point is one place rather than a
  // set of screens that disagree about where the flow starts.
  const [step, setStep] = useState(STEP_PEOPLE);
  const [formData, setFormData] = useState(initialFormData);

  const [status, setStatus] = useState('idle');
  const [queueStats, setQueueStats] = useState(initialStats);
  const [activeMatch, setActiveMatch] = useState(null);
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);
  const [connected, setConnected] = useState(false);
  const [restoring, setRestoring] = useState(true);
  // The last mutually-accepted match, so reopening Instant Match shows who
  // you were paired with instead of a blank form. Server-owned, so it
  // survives reloads and follows the user across devices.
  const [recentMatch, setRecentMatch] = useState(null);

  // ── Dedicated chat ─────────────────────────────────────────────────────────
  // The 24h conversation is its own state machine, owned by the server. This
  // provider holds the overlay's open/closed flag; everything about whether
  // the chat exists, is live, or has ended comes from the hook.
  const [chatOverlayOpen, setChatOverlayOpen] = useState(false);
  const [leaving, setLeaving] = useState(false);

  // ── Unread ────────────────────────────────────────────────────────────────
  // Session-scoped, and only ever about the *current* session: it is seeded
  // from the server's count for this session, reset whenever the session
  // changes, and cleared when the session ends. There is nowhere for a
  // previous session's badge to survive.
  const [unreadCount, setUnreadCount] = useState(0);

  // Message ids already counted, so a duplicate `message:new` — two listeners
  // during a StrictMode double-mount, an event replayed after a reconnect —
  // cannot inflate the badge. Cleared with the session.
  const countedMessageIds = useRef(new Set());

  // Read inside socket handlers that must not re-subscribe on every render.
  const chatOverlayOpenRef = useRef(chatOverlayOpen);
  chatOverlayOpenRef.current = chatOverlayOpen;

  /**
   * Everything on this device that was keyed by an ended session's chat.
   *
   * The server deletes the messages when a session ends; this is the other
   * half. Without it a reload could rebuild the thread from IndexedDB, or the
   * query cache could hand the next screen a list of messages belonging to a
   * conversation that no longer exists — which is exactly how "old messages
   * from a previous match" came back.
   */
  const purgeSessionCaches = useCallback((state) => {
    const convId = state?.conversationId;
    if (!convId) return;
    queryClient.removeQueries({ queryKey: ['messages', convId], exact: false });
    idbDeleteConversationMessages(convId).catch(() => {});
    setUnreadCount(0);
    countedMessageIds.current = new Set();
  }, [queryClient]);

  const {
    chat, refresh: refreshChat, leave: leaveChatSession, onCountdownElapsed,
    setChat, dismissEnded, hydrate: hydrateChat,
  } = useInstantMatchChatState({
    enabled: Boolean(currentUser?.id) && isVerified,
    onSessionEnded: purgeSessionCaches,
  });

  const statusRef = useRef(status);
  const resyncInFlightRef = useRef(false);
  const timedOutResyncRef = useRef(null);
  const readReceiptTimerRef = useRef(null);
  const isVerifiedRef = useRef(isVerified);
  isVerifiedRef.current = isVerified;
  statusRef.current = status;

  const chatRef = useRef(chat);
  chatRef.current = chat;

  const activeMatchRef = useRef(activeMatch);
  activeMatchRef.current = activeMatch;

  // Read by `requestMatch`, which must restore the form if a request fails
  // without re-creating itself on every keystroke in the form.
  const formDataRef = useRef(formData);
  formDataRef.current = formData;

  // Read inside callbacks that must not re-create themselves (and re-render
  // every consumer) each time a new match lands.
  const recentMatchRef = useRef(recentMatch);
  recentMatchRef.current = recentMatch;

  // One navigation at a time: double-tapping "Open chat" during the resync
  // below would otherwise fire two syncs and two navigations.
  const openingChatRef = useRef(false);

  // One leave at a time. Two tabs or a double tap are both safe on the
  // server, but there is no reason to spend the round trips.
  const leavingRef = useRef(false);

  // Guards a second submit while the first is still in flight, closing the
  // double-tap window that a `busy` state alone leaves open across renders.
  const inFlightRef = useRef(false);

  // The celebration-then-navigate timer. Held so unmounting (or a state
  // change that outruns it) cannot fire a navigation into a dead tree.
  const matchedHandoffRef = useRef(null);
  useEffect(() => () => {
    if (matchedHandoffRef.current) window.clearTimeout(matchedHandoffRef.current);
  }, []);

  const isBusyState = status === 'match_found' || status === 'waiting' || status === 'matched';

  // ── Transport ───────────────────────────────────────────────────────────────
  // Held for the provider's whole lifetime. Instant Match rides the app's
  // existing socket, so this costs nothing extra and means a match can arrive
  // while the sheet is closed or minimised.
  useEffect(() => {
    if (!currentUser?.id || !isVerified) return undefined;
    return matchSocketClient.acquire();
  }, [currentUser?.id, isVerified]);

  /**
   * Pulls authoritative state from the server. Runs on mount and after every
   * reconnect, so a page reload or a dropped connection mid-search restores
   * the real state instead of stranding the user on a dead screen.
   */
  const resync = useCallback(async () => {
    // One at a time (IM-25): a cold start used to send two — the request held
    // for the connection, then the connection listener's own — and a resume
    // landing with a reconnect would add a third.
    if (resyncInFlightRef.current) return;
    resyncInFlightRef.current = true;
    let res;
    try {
      res = await matchSocketClient.sync();
    } finally {
      resyncInFlightRef.current = false;
    }
    if (!res.ok) {
      setRestoring(false);
      return;
    }
    const state = res.data?.state;
    setRestoring(false);
    if (!state) return;

    setRecentMatch(state.recentMatch ?? null);

    if (state.pendingMatch) {
      // Only adopt a pending match we are not already mid-response on —
      // otherwise a reconnect while the accept is in flight would throw the
      // user back to an un-answered card they have already answered.
      if (statusRef.current !== 'waiting' && inFlightRef.current === false) {
        setActiveMatch(state.pendingMatch);
        // A request this user sent is already their yes: show the wait.
        setStatus(state.pendingMatch.awaitingOther ? 'waiting' : 'match_found');
      }
      return;
    }
    if (state.queued) {
      setFormData((prev) => ({
        ...prev,
        activity: state.queued.activity,
        timePreference: state.queued.timePreference,
        optionalDetail: state.queued.optionalDetail || '',
        location: { ...prev.location, area: state.queued.area || '' },
      }));
      setQueueStats(state.stats || initialStats);
      setStatus('searching');
      setStep(STEP_SEARCHING);
      return;
    }
    // Server says we are neither queued nor holding a live match. Settle on
    // the state its data actually supports: `matched` while the 24h chat is
    // still alive, otherwise idle. This is the single place a stale
    // searching/matched screen gets corrected after a reload or reconnect.
    const hasLiveChat = Boolean(state.recentMatch?.chatId);
    setActiveMatch(null);
    setStatus((prev) => {
      // A handoff animation in flight owns the state until its timer fires.
      if (prev === 'matched' && matchedHandoffRef.current) return prev;
      if (hasLiveChat) return 'matched';
      return prev === 'idle' ? prev : 'idle';
    });
  }, []);

  useEffect(() => {
    if (!currentUser?.id || !isVerified) return undefined;

    const offStatus = matchSocketClient.on('transport:status', ({ connected: isUp }) => {
      setConnected(isUp);
      if (isUp) resync();
    });

    // Coming back to the app re-reads the state (IM-21). A match or a pass
    // pushed while the app was in the background (an Android WebView is
    // suspended there) was lost until the next reconnect, so the person sat
    // on "searching" while actually matched.
    const onVisible = () => {
      if (pageVisible() && matchSocketClient.connected) resync();
    };
    document.addEventListener('visibilitychange', onVisible);

    const offStats = matchSocketClient.on('queue:stats', (stats) => {
      if (stats && typeof stats.count === 'number') setQueueStats(stats);
    });

    const offFound = matchSocketClient.on('match:found', (match) => {
      if (!match?.matchId || !match?.candidate) return;
      setError(null);
      setActiveMatch(match);
      // `awaitingOther`: this user sent the request, so they wait for the
      // other side rather than being asked to accept their own request.
      setStatus(match.awaitingOther ? 'waiting' : 'match_found');
      if (!match.awaitingOther) notifyMatchFound(match);
    });

    // Accepted on another tab or device (IM-19): this screen moves to the
    // wait too, instead of still offering a Pass on a match already answered.
    // Builds without this handler ignore the event and resync on focus.
    const offWaiting = matchSocketClient.on('match:waiting', ({ matchId } = {}) => {
      const current = activeMatchRef.current;
      if (!matchId || current?.matchId !== matchId) return;
      setActiveMatch({ ...current, awaitingOther: true, requestSent: false });
      if (statusRef.current === 'match_found') setStatus('waiting');
    });

    // The other side has accepted this match (IM-26): the card says so.
    const offPartnerAccepted = matchSocketClient.on('match:partner_accepted', ({ matchId } = {}) => {
      const current = activeMatchRef.current;
      if (!matchId || current?.matchId !== matchId) return;
      setActiveMatch({ ...current, partnerAccepted: true });
    });

    const offAccepted = matchSocketClient.on('match:accepted', (payload = {}) => {
      const { chatId, matchId, candidate, activity, expiresAt } = payload;
      setStatus('matched');
      setSheetOpen(false);

      // The server now sends the pairing with the acceptance, so the Matched
      // state no longer depends on this tab having seen `match:found`. That
      // is what makes it survive a reload, a second device, or a socket that
      // reconnected between the match and the accept.
      setActiveMatch((current) => {
        const resolved = candidate || current?.candidate || null;
        if (resolved) {
          setRecentMatch({
            matchId: matchId || current?.matchId || null,
            candidate: resolved,
            activity: activity || current?.activity || '',
            chatId: chatId ?? null,
            expiresAt: expiresAt ?? null,
            matchedAt: Date.now(),
          });
        }
        return current;
      });

      // The conversation list has a new chat in it now. Refetch rather than
      // invalidate-and-wait so the chat route finds it already cached.
      // One request (FEF-22): invalidating already refetched the active list,
      // and the refetch that followed cancelled it and asked again. Inactive
      // copies are only marked stale.
      queryClient.invalidateQueries({ queryKey: ['conversations'], refetchType: 'none' });
      queryClient.refetchQueries({ queryKey: ['conversations'], type: 'active' });

      // Hold the celebration briefly, then hand over to the chat.
      matchedHandoffRef.current = window.setTimeout(() => {
        matchedHandoffRef.current = null;
        setActiveMatch(null);
        setFormData(initialFormData);
        setStep(STEP_PEOPLE);
        // Deliberately NOT back to 'idle': the user has a live 24h chat, and
        // the launcher must keep saying so. `matched` clears when the chat
        // expires, when they dismiss it, or when they start a new search.
        setStatus('matched');
        // The celebration hands over to the *dedicated* Instant Match chat,
        // never to /messages. This conversation is not listed there and does
        // not belong there; routing into Messages would undo the separation
        // the whole feature depends on.
        refreshChat().then((fresh) => {
          if (fresh) setChatOverlayOpen(true);
          else showToast("You're matched. Open the chat from Instant Match.", 'success');
        });
      }, 1600);
    });

    const offDeclined = matchSocketClient.on('match:declined', ({ reason, requeued } = {}) => {
      setActiveMatch(null);
      setBusy(false);
      inFlightRef.current = false;
      if (reason) showToast(reason);
      // The server tells us whether it put us back in the queue, so the UI
      // never has to guess which side declined.
      if (requeued) {
        setStatus('searching');
        setStep(STEP_SEARCHING);
      } else {
        setStatus('idle');
        setStep(STEP_PEOPLE);
        setFormData(initialFormData);
        setSheetOpen(false);
      }
    });

    // The server re-queued us. It has already done the work — we only catch up.
    const offResumed = matchSocketClient.on('search:resumed', () => {
      setActiveMatch(null);
      setStatus('searching');
      setStep(STEP_SEARCHING);
    });

    setConnected(matchSocketClient.connected);
    resync();

    return () => {
      document.removeEventListener('visibilitychange', onVisible);
      offStatus(); offStats(); offFound(); offWaiting(); offPartnerAccepted(); offAccepted(); offDeclined(); offResumed();
    };
  }, [currentUser?.id, isVerified, queryClient, resync, refreshChat]);

  /**
   * The boot read.
   *
   * Runs before — and independently of — the socket. `resync` and the chat
   * hook both answer the same questions, but they answer them over the socket,
   * which cannot reply until it has connected and authenticated. That is what
   * produced the long wrong-state window: a matched user's launcher rendered
   * its unmatched default until the connection came up, then flipped to
   * "Matched" half a minute later. Nothing was polling; the wait *was* the
   * connect.
   *
   * So the active session is now part of application initialization. One HTTP
   * request, issued with the app's other startup reads, settles the state
   * before anything renders a verdict — and `restoring` keeps the launcher in
   * its initializing state until it lands, so the wrong button is never shown
   * at all rather than shown and corrected.
   *
   * The socket path is untouched and still authoritative afterwards: this only
   * removes the client's dependency on it for the first answer.
   */
  useEffect(() => {
    if (!currentUser?.id || !isVerified) {
      setRestoring(false);
      return undefined;
    }

    let cancelled = false;
    setRestoring(true);

    (async () => {
      try {
        const res = await instantMatchApi.getState();
        if (cancelled) return;
        const data = res?.data ?? res;

        hydrateChat(data?.chat ?? null);

        const state = data?.state;
        if (state) {
          setRecentMatch(state.recentMatch ?? null);
          if (state.pendingMatch) {
            setActiveMatch(state.pendingMatch);
            setStatus(state.pendingMatch.awaitingOther ? 'waiting' : 'match_found');
          } else if (state.queued) {
            setFormData((prev) => ({
              ...prev,
              activity: state.queued.activity,
              timePreference: state.queued.timePreference,
              optionalDetail: state.queued.optionalDetail || '',
              location: { ...prev.location, area: state.queued.area || '' },
            }));
            setQueueStats(state.stats || initialStats);
            setStatus('searching');
            setStep(STEP_SEARCHING);
          } else if (data?.chat?.isActive || state.recentMatch?.chatId) {
            setStatus('matched');
          }
        }
      } catch (_) {
        // A failed boot read is not a verdict about the user's state — the
        // socket resync will still answer. Falling out of `restoring` is what
        // matters, so the UI is never stuck on a skeleton.
      } finally {
        if (!cancelled) setRestoring(false);
      }
    })();

    return () => { cancelled = true; };
  }, [currentUser?.id, isVerified, hydrateChat]);

  // ── Unread badge ───────────────────────────────────────────────────────────

  /**
   * A new session starts with its own unread state, seeded from the server.
   *
   * Keyed on the match id, so switching sessions resets the count and the
   * dedupe set rather than carrying either across — the mechanism that stopped
   * a previous pairing's badge showing up on a new one. The server's count is
   * adopted only on a *change* of session; within a session the realtime
   * increments and the local clear own the number, so a refetch cannot undo a
   * badge the user just cleared.
   */
  const sessionKeyRef = useRef(null);
  useEffect(() => {
    const key = chat?.isActive ? chat.matchId : null;
    if (key === sessionKeyRef.current) return;
    sessionKeyRef.current = key;
    countedMessageIds.current = new Set();
    setUnreadCount(key ? (chat?.unreadCount ?? 0) : 0);
  }, [chat?.matchId, chat?.isActive, chat?.unreadCount]);

  /**
   * Mark the current session's chat read, here and on the server.
   *
   * Called when the overlay opens and while it is open, so the badge clears
   * the moment the user is actually looking at the conversation — and stays
   * clear for the next reload, because the server's per-participant counter is
   * the same one the boot read seeds from.
   */
  const markInstantChatRead = useCallback(() => {
    setUnreadCount(0);
    // One request per burst, and only while the chat can actually be seen
    // (FEF-23): every incoming message used to send its own POST, including
    // while the app was hidden, marking read what nobody had read. Coming
    // back to the open chat marks it then (the visibility listener below).
    window.clearTimeout(readReceiptTimerRef.current);
    readReceiptTimerRef.current = window.setTimeout(() => {
      readReceiptTimerRef.current = null;
      const convId = chatRef.current?.conversationId;
      if (!convId || !pageVisible()) return;
      messagesApi.markAsRead(convId).catch(() => {});
    }, READ_RECEIPT_DEBOUNCE_MS);
  }, []);

  useEffect(() => {
    const onVisible = () => {
      if (pageVisible() && chatOverlayOpenRef.current && chatRef.current?.isActive) {
        markInstantChatRead();
      }
    };
    document.addEventListener('visibilitychange', onVisible);
    return () => {
      document.removeEventListener('visibilitychange', onVisible);
      window.clearTimeout(readReceiptTimerRef.current);
      window.clearTimeout(timedOutResyncRef.current);
    };
  }, [markInstantChatRead]);

  /**
   * Incoming messages, counted only when they belong to the live session, came
   * from the other person, and the user is not looking at the chat.
   *
   * One subscription for the provider's lifetime, through the same fan-out
   * client the rest of Instant Match uses — so React re-renders and
   * StrictMode's double-invoke cannot leave two listeners both incrementing
   * for one message. The id set makes a genuinely duplicated event harmless
   * on top of that.
   */
  useEffect(() => {
    if (!currentUser?.id || !isVerified) return undefined;

    const off = matchSocketClient.on('message:new', (payload) => {
      const { count, markRead, messageId } = evaluateUnread({
        message: payload?.message || payload,
        envelopeConversationId: payload?.conversationId,
        session: chatRef.current,
        currentUserId: currentUser.id,
        isViewing: chatOverlayOpenRef.current,
        counted: countedMessageIds.current,
      });

      // Only messages that belonged to this session are remembered; the set
      // is the dedupe key for this session's badge, not a log of every event.
      if (messageId && (count || markRead)) countedMessageIds.current.add(messageId);
      if (markRead) markInstantChatRead();
      if (count) setUnreadCount((n) => n + 1);
    });

    return off;
  }, [currentUser?.id, isVerified, markInstantChatRead]);

  // Opening the chat is what marks it read — including the case where the
  // overlay is already open when a message lands, handled above.
  useEffect(() => {
    if (chatOverlayOpen && chat?.isActive) markInstantChatRead();
  }, [chatOverlayOpen, chat?.isActive, chat?.matchId, markInstantChatRead]);

  // ── Sheet ───────────────────────────────────────────────────────────────────

  const openSheet = useCallback(() => {
    if (!isVerified) return;
    setError(null);
    setSheetOpen(true);
    setStep((prev) => (statusRef.current === 'searching' ? STEP_SEARCHING : prev));
  }, [isVerified]);

  const closeSheet = useCallback(() => {
    // A live match card must be answered, not dismissed — that one is a
    // decision with a countdown behind it.
    //
    // 'matched' is NOT in that set any more. It used to be a 1.6s celebration
    // that closed itself, so blocking it was harmless; now it is the state a
    // user sits in for the whole 24h chat, and this guard was leaving the
    // close button permanently dead on the matched panel.
    if (statusRef.current === 'match_found') return;
    setSheetOpen(false);
    setError(null);
    // Closing the sheet on the "they left" panel means the ending has been
    // read. Acknowledge it so the next tap on the launcher opens step one
    // instead of replaying the same notice.
    if (chatRef.current && !chatRef.current.isActive) {
      dismissEnded();
      setRecentMatch(null);
      setActiveMatch(null);
      setStatus((prev) => (prev === 'searching' ? prev : 'idle'));
      setFormData(initialFormData);
      setStep(STEP_PEOPLE);
    }
    // Minimising while searching keeps the search alive — the connection is
    // held by the provider, not by the sheet.
  }, [dismissEnded]);

  const nextStep = useCallback(() => setStep((s) => Math.min(STEP_LOCATION, s + 1)), []);
  const prevStep = useCallback(() => setStep((s) => Math.max(STEP_PEOPLE, s - 1)), []);

  const updateFormData = useCallback((fields) => {
    setError(null);
    setFormData((prev) => ({ ...prev, ...fields }));
  }, []);

  const resetForm = useCallback(() => {
    setFormData(initialFormData);
    setStep(STEP_PEOPLE);
    setError(null);
  }, []);

  // ── Actions ─────────────────────────────────────────────────────────────────

  const startSearch = useCallback(async () => {
    if (!isVerified || inFlightRef.current) return;

    const check = validateRequest(formData);
    if (!check.valid) {
      setError(check.message);
      setStep(check.step);
      return;
    }

    inFlightRef.current = true;
    setBusy(true);
    setError(null);
    // Starting a new search retires the previous pairing from the UI. The
    // chat itself lives out its 24 hours in Messages either way.
    setRecentMatch(null);
    // Optimistic: show the searching screen immediately, and roll back below
    // if the server refuses.
    setStatus('searching');
    setStep(STEP_SEARCHING);

    requestNotificationPermission();

    const res = await matchSocketClient.joinQueue({
      campus: getCollegeName(currentUser),
      activity: formData.activity,
      timePreference: formData.timePreference,
      optionalDetail: formData.optionalDetail || undefined,
      location: {
        area: formData.location.area || undefined,
        gps: formData.location.gps
          ? {
              latitude: formData.location.gps.latitude,
              longitude: formData.location.gps.longitude,
            }
          : undefined,
      },
    });

    inFlightRef.current = false;
    setBusy(false);

    if (!res.ok) {
      // Never leave someone on a searching screen the server knows nothing
      // about — that was the old silent failure.
      setStatus('idle');
      setStep(STEP_LOCATION);
      setError(res.error);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps -- isVerified omitted deliberately to avoid re-registration loop
  }, [formData, currentUser]);

  const cancelSearch = useCallback(async () => {
    if (inFlightRef.current) return;
    inFlightRef.current = true;
    setBusy(true);

    const res = await matchSocketClient.cancelQueue();

    inFlightRef.current = false;
    setBusy(false);

    if (!res.ok) {
      setError(res.error);
      showToast(res.error, 'error');
      return; // stay on the searching screen: we are still queued
    }
    setStatus('idle');
    setActiveMatch(null);
    resetForm();
  }, [resetForm]);

  const respondToMatch = useCallback(async (action) => {
    const match = activeMatch;
    if (!match || inFlightRef.current) return;
    // A request this user sent can be withdrawn while they wait; everything
    // else is answered only from the card that asks.
    const withdrawing = action === 'decline'
      && statusRef.current === 'waiting' && isRequestSent(match);
    if (statusRef.current !== 'match_found' && !withdrawing) return;

    inFlightRef.current = true;
    setBusy(true);
    setError(null);

    // Accepting is a two-party handshake — reflect the wait rather than
    // pretending the chat is already open.
    if (action === 'accept') setStatus('waiting');

    const res = await matchSocketClient.respondToMatch(match.matchId, action);

    inFlightRef.current = false;
    setBusy(false);

    if (!res.ok) {
      // The match may simply have expired under us; the server will follow up
      // with match:declined either way.
      setError(res.error);
      showToast(res.error, 'error');
      // Only a failed *accept* returns to the card that asks. A failed
      // withdrawal stays on the wait: that card has nothing to accept.
      if (action === 'accept' && statusRef.current === 'waiting') setStatus('match_found');
    }
  }, [activeMatch]);

  /**
   * Ask one person on the roster to match, directly.
   *
   * Mid-search it simply interrupts the search. From the opening screen it
   * also starts one — for what *they* are up for, at their timing — in the
   * same server step, so the ranker cannot hand this user to somebody else
   * in between. Either way the server pairs us with our yes already given
   * and answers with `match:found` (`awaitingOther`), which shows the wait;
   * a pass or a timeout comes back as `match:declined` with `requeued`, so
   * the search carries on. Returns whether the request went out.
   */
  const requestMatch = useCallback(async (person) => {
    const targetUserId = person?.user?.id;
    if (!isVerifiedRef.current || !targetUserId || inFlightRef.current) return false;
    const current = statusRef.current;
    if (current !== 'searching' && current !== 'idle') return false;

    let search;
    let previousForm = null;
    if (current !== 'searching') {
      previousForm = formDataRef.current;
      const next = {
        ...initialFormData,
        activity: person.activity,
        timePreference: person.timePreference || 'now',
      };
      setFormData(next);
      search = {
        campus: getCollegeName(currentUser),
        activity: next.activity,
        timePreference: next.timePreference,
        location: {},
      };
    }

    inFlightRef.current = true;
    setBusy(true);
    const res = await matchSocketClient.requestMatch(targetUserId, search);
    inFlightRef.current = false;
    setBusy(false);

    if (!res.ok) {
      // Nothing was started: put back whatever the form held before.
      if (previousForm) setFormData(previousForm);
      // 409: a pass or an unanswered match between the two moments ago
      // ("They passed just now. You can ask again in 4 min.") — not a fault,
      // so a plain notice rather than an error.
      showToast(res.error || 'Could not send your request', res.code === 409 ? 'default' : 'error');
      return false;
    }
    if (search) {
      // The search exists now; a pass will bring this screen back to it.
      // `match:found` may already have moved us to the wait — only an idle
      // status is caught up.
      setRecentMatch(null);
      setStep(STEP_SEARCHING);
      setStatus((prev) => (prev === 'idle' ? 'searching' : prev));
    }
    return true;
  }, [currentUser]);

  /**
   * Our countdown emptied. We deliberately do not auto-decline: declining
   * would mark this user as the one who passed and skip their re-queue, while
   * the server's expiry sweep correctly returns *both* sides to the queue.
   */
  const handleMatchTimeout = useCallback(() => {
    setStatus((prev) => (prev === 'match_found' ? 'timed_out' : prev));
    // The server's sweep (every 10 s) settles a timed-out match and tells us.
    // If that push is lost, ask (IM-24): "Time's up" waited for an event
    // that might never come, until the next reconnect.
    window.clearTimeout(timedOutResyncRef.current);
    timedOutResyncRef.current = window.setTimeout(() => {
      timedOutResyncRef.current = null;
      if (statusRef.current === 'timed_out') resync();
    }, TIMED_OUT_RESYNC_MS);
  }, [resync]);

  const dismissError = useCallback(() => setError(null), []);

  /**
   * Jump back into the conversation the match opened.
   *
   * The chat id can legitimately be missing for a moment — the accept event
   * raced ahead of the conversation write, or this tab reconnected mid-match
   * — so an absent id asks the server for the authoritative state and routes
   * on the answer, instead of the old silent `return` that made the button
   * look broken.
   */
  const openMatchChat = useCallback(async () => {
    if (!isVerified || openingChatRef.current) return;

    // Opens the dedicated Instant Match surface — deliberately NOT a route
    // into /messages. This conversation does not live there, is not listed
    // there, and sending the user there would undo the separation the whole
    // feature rests on.
    if (chatRef.current?.isActive) {
      setSheetOpen(false);
      setChatOverlayOpen(true);
      return;
    }

    openingChatRef.current = true;
    setBusy(true);
    try {
      // No live chat in hand: ask the server rather than doing nothing. The
      // accept may have raced ahead of the conversation write, or this tab
      // may have reconnected mid-match.
      const fresh = await refreshChat();
      if (fresh?.isActive) {
        setSheetOpen(false);
        setChatOverlayOpen(true);
      } else if (fresh) {
        // It exists but has ended — show the ending in place, with its
        // reason, rather than a dead button or a wrong route.
        setChatOverlayOpen(true);
      } else {
        setStatus('idle');
        setRecentMatch(null);
        showToast('That chat has closed. Start a new search.', 'error');
      }
    } finally {
      openingChatRef.current = false;
      setBusy(false);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps -- isVerified omitted deliberately to avoid re-registration loop
  }, [refreshChat]);

  /**
   * Open the Instant Match chat from outside the Instant Match tree.
   *
   * Notifications are the reason this exists. A tap on an Instant Match
   * message notification has to land on this overlay, but the surfaces that
   * handle notification taps — the global SocketManager, the notifications
   * route — sit outside (or above) this provider and cannot call
   * `openMatchChat` through the context. A window event is the seam: they
   * announce the intent, and the one component that actually owns this state
   * acts on it.
   *
   * Routing to `/messages/<id>` instead, which is what those surfaces used to
   * do for every message notification alike, drops the user into the section
   * an Instant Match conversation is deliberately absent from.
   */
  useEffect(() => {
    if (!isVerified) return undefined;
    const onOpenRequest = () => { openMatchChat(); };
    window.addEventListener(INSTANT_MATCH_OPEN_CHAT_EVENT, onOpenRequest);
    return () => window.removeEventListener(INSTANT_MATCH_OPEN_CHAT_EVENT, onOpenRequest);
  }, [isVerified, openMatchChat]);

  const closeChatOverlay = useCallback(() => {
    setChatOverlayOpen(false);
    // Same rule as the sheet: an ending the user has closed is done being shown.
    if (chatRef.current && !chatRef.current.isActive) dismissEnded();
  }, [dismissEnded]);

  /**
   * "Find someone new".
   *
   * Ends the match on the server, then drops the user straight into the
   * matching flow — one action, not a walk back through screens. Passing
   * `alreadyEnded` skips the leave call for a chat that is already over
   * (expired, or the other person left) while taking the same path onward.
   */
  const leaveMatch = useCallback(async ({ alreadyEnded = false } = {}) => {
    if (leavingRef.current) return false;
    leavingRef.current = true;
    setLeaving(true);

    try {
      if (!alreadyEnded) {
        const res = await leaveChatSession(chatRef.current?.matchId);
        if (!res.ok) {
          showToast(res.error || 'Could not leave this match', 'error');
          return false;
        }
      }

      // Local state follows the server's, then hands over to matching.
      //
      // Clearing `chat` matters as much as clearing `recentMatch`. The server
      // answers a leave with the *ended* session — correct, and what the other
      // person needs — but for the person who just walked away it is history,
      // not state. Leaving it set kept the matched panel on screen (rendered
      // from a partner it no longer knew, so the name read "THEM") instead of
      // handing them the search form they asked for.
      setChat(null);
      setChatOverlayOpen(false);
      setRecentMatch(null);
      setActiveMatch(null);
      setStatus('idle');
      setFormData(initialFormData);
      // The one place that deliberately skips the roster: "find someone new"
      // is already a decision to search, so it opens on the first question
      // rather than making the user pass the list to get there.
      setStep(STEP_ACTIVITY);
      setSheetOpen(true);
      return true;
    } finally {
      leavingRef.current = false;
      setLeaving(false);
    }
  }, [leaveChatSession, setChat]);

  /** Clear the panel and drop the user back into a fresh search. */
  const dismissRecentMatch = useCallback(() => {
    setRecentMatch(null);
    setStatus((prev) => (prev === 'matched' ? 'idle' : prev));
    setFormData(initialFormData);
    setStep(STEP_PEOPLE);
  }, []);

  /**
   * What the launcher should render. Derived from one place so the button can
   * never disagree with the state machine — the old FAB re-derived
   * "searching" from `status` and had no notion of the other outcomes, which
   * is how it got stuck showing a plain Match button after a real match.
   */
  const buttonState = useMemo(() => {
    // Nothing is known yet. Rendering the idle launcher here is what made a
    // matched user watch a plain "Match" button until the socket caught up, so
    // initializing is a state of its own rather than a synonym for idle.
    if (restoring) return 'initializing';
    if (!connected) {
      // Only surface the reconnect while something is actually at stake.
      if (status === 'searching') return 'reconnecting';
    }
    if (status === 'searching') return 'searching';
    if (status === 'match_found' || status === 'waiting' || status === 'timed_out') {
      return 'responding';
    }
    // A live 24h chat is the truest signal that this user is matched — it
    // comes from the server and survives reloads, reconnects and other tabs.
    if (chat?.isActive) return 'matched';
    if (status === 'matched' || (recentMatch && recentMatch.chatId)) return 'matched';
    // A chat that has ended still deserves its own launcher state, so the
    // user is told what happened rather than silently dropped back to idle.
    if (chat && !chat.isActive) return 'ended';
    if (error) return 'error';
    return 'idle';
  }, [restoring, status, connected, recentMatch, error, chat]);

  /**
   * The one lifecycle state for the whole feature.
   *
   * `buttonState` answers "what does the launcher draw"; this answers "where
   * is this user in the Instant Match lifecycle", and anything that needs the
   * second question reads it here rather than re-deriving an answer from
   * `status`, `chat` and `recentMatch` separately and disagreeing with the
   * launcher. Derived, never stored, so it cannot drift from its parts.
   */
  const matchState = useMemo(() => {
    if (restoring) return 'initializing';
    if (leaving) return 'ending';
    if (status === 'searching' || status === 'match_found'
      || status === 'waiting' || status === 'timed_out') {
      return 'searching';
    }
    if (chat?.isActive) return 'matched';
    if (status === 'matched' || recentMatch?.chatId) return 'matched';
    if (chat && !chat.isActive) return 'ended';
    if (error) return 'error';
    return 'unmatched';
  }, [restoring, leaving, status, chat, recentMatch, error]);

  /**
   * The pairing outlives the celebration but not the chat. When the 24h
   * window closes, drop back to idle on our own rather than leaving a
   * "Matched" button pointing at a conversation the server has deleted.
   */
  useEffect(() => {
    const expiry = recentMatch?.expiresAt;
    if (!expiry) return undefined;
    const ms = expiry - Date.now();
    if (ms <= 0) {
      setRecentMatch(null);
      setStatus((prev) => (prev === 'matched' ? 'idle' : prev));
      return undefined;
    }
    // setTimeout saturates past ~24.8 days; a 24h window is safely inside it.
    const t = window.setTimeout(() => {
      setRecentMatch(null);
      setStatus((prev) => (prev === 'matched' ? 'idle' : prev));
    }, ms);
    return () => window.clearTimeout(t);
  }, [recentMatch?.expiresAt]);

  /**
   * The window the launcher's ring depletes over: from the moment the match
   * was made to the moment its chat closes. Null whenever there is nothing
   * counting down, so the ring is simply absent rather than sitting full.
   */
  const matchCountdown = useMemo(() => {
    // The chat session is the authority on the deadline; `recentMatch` is a
    // fallback for the moment between accepting and the chat state landing.
    const expiresAt = chat?.expiresAt ?? recentMatch?.expiresAt;
    if (!expiresAt || (chat && !chat.isActive)) return null;
    // `matchedAt` is when this client learned of the match; fall back to a
    // 24h window so a snapshot without it still produces a sane arc.
    const startedAt = chat?.createdAt ?? recentMatch?.matchedAt ?? expiresAt - 24 * 60 * 60 * 1000;
    if (!(expiresAt > startedAt)) return null;
    return { startedAt, expiresAt };
  }, [chat, recentMatch?.expiresAt, recentMatch?.matchedAt]);

  /** The other person, resolved for the chat header and the ended screens. */
  const matchPartner = useMemo(() => {
    if (recentMatch?.candidate && (!chat || recentMatch.candidate.id === chat.otherUserId)) {
      return recentMatch.candidate;
    }
    if (activeMatch?.candidate && activeMatch.candidate.id === chat?.otherUserId) {
      return activeMatch.candidate;
    }
    return recentMatch?.candidate ?? null;
  }, [recentMatch, activeMatch, chat]);

  // The countdown lives on the chat, so hand the hook's elapsed callback
  // along with it rather than making the overlay reach for both.
  const chatWithCallback = useMemo(
    () => (chat ? { ...chat, onCountdownElapsed } : null),
    [chat, onCountdownElapsed],
  );

  const value = useMemo(() => ({
    sheetOpen, step, formData, status, buttonState, matchCountdown,
    activeMatch,
    chat: chatWithCallback, chatOverlayOpen, matchPartner, leaving,
    matchState, unreadCount, hasUnreadMessages: unreadCount > 0,
    markInstantChatRead,
    closeChatOverlay, leaveMatch, refreshChat,
    error, busy, connected, restoring, isBusyState, recentMatch,
    openSheet, closeSheet, nextStep, prevStep, setStep,
    updateFormData, resetForm, startSearch, cancelSearch,
    respondToMatch, requestMatch, handleMatchTimeout, dismissError,
    openMatchChat, dismissRecentMatch, isVerified,
  }), [
    sheetOpen, step, formData, status, buttonState, matchCountdown,
    activeMatch,
    chatWithCallback, chatOverlayOpen, matchPartner, leaving,
    matchState, unreadCount, markInstantChatRead,
    closeChatOverlay, leaveMatch, refreshChat,
    error, busy, connected, restoring, isBusyState, recentMatch,
    openSheet, closeSheet, nextStep, prevStep,
    updateFormData, resetForm, startSearch, cancelSearch,
    respondToMatch, requestMatch, handleMatchTimeout, dismissError,
    openMatchChat, dismissRecentMatch, isVerified,
  ]);

  return (
    <InstantMatchContext.Provider value={value}>
      <InstantMatchQueueContext.Provider value={queueStats}>
        {children}
      </InstantMatchQueueContext.Provider>
    </InstantMatchContext.Provider>
  );
}

/** Asks once, only at the moment it becomes useful — when a search starts. */
function requestNotificationPermission() {
  try {
    if ('Notification' in window && Notification.permission === 'default') {
      Notification.requestPermission().catch(() => {});
    }
  } catch {
    // Unsupported or blocked by policy — matching works fine without it.
  }
}

function notifyMatchFound(match) {
  try {
    if (!document.hidden) return;
    if (!('Notification' in window) || Notification.permission !== 'granted') return;
    const name = match.candidate?.displayName || 'Someone';
    new Notification('Match found', {
      body: `${name} is up for ${match.activity}. Tap to respond.`,
      icon: '/logo-192.png',
      tag: `instant-match-${match.matchId}`,
    });
  } catch {
    // Notifications are a nicety; never let one break the match flow.
  }
}

export function useInstantMatch() {
  const context = useContext(InstantMatchContext);
  if (!context) {
    throw new Error('useInstantMatch must be used within an InstantMatchProvider');
  }
  return context;
}
