import PushOptInCard from '@shared/push/PushOptInCard';
import { useCallback, useMemo, useState, useEffect, useRef } from 'react';
import { useNavigate } from 'react-router-dom';
import { useUrlState } from '@shared/hooks/useUrlState';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { useNotifications } from '@shared/hooks/useNotifications';
import { useAuth } from '@shared/context/AuthContext';
import { activitiesApi } from '@shared/api/apiClient';
import { showToast } from '@shared/utils/toast';
import { timeAgo } from '@shared/utils/time';
import { ErrorState, OfflineState } from '@shared/components/ui/StateViews';
import { useOnlineStatus } from '@shared/lib/networkStatus';
import PageHeader from '@layout/PageHeader';
import PullToRefresh from '@shared/components/PullToRefresh';
import { useSystemBars } from '@shared/hooks/useSystemBars';

import NotificationList from '../components/NotificationList';
import FollowRequestsRow from '../components/FollowRequestsRow';
import InvitationList from '../components/InvitationList';
import NotificationsLoading from '../components/NotificationsLoading';
import styles from './NotificationsRoute.module.css';
import { useUsersMap } from '@shared/hooks/useUsersMap';
import { FOLLOW_REQUESTS_KEY } from '@shared/hooks/useFollowRequests';

import { requestOpenInstantMatchChat } from '@features/instant-match/context/InstantMatchContext';
import { isInstantChatNotification } from '@shared/utils/instantChatRouting';
import { groupNotifications } from '../utils/groupNotifications';
import {
  INVITE_STATUS,
  inviteFromNotification,
  patchInviteNotification,
  resolveInviteStatus,
} from '../utils/inviteLifecycle';
import { useGuardedMutation } from '@shared/hooks/useGuardedMutation';

/**
 * Pure, and identical on every render — so it lives out here rather than being
 * rebuilt inside the component on each one.
 */
const SAFE_ID = /^[a-zA-Z0-9_-]{1,64}$/;
const safeId = (v) => (v && SAFE_ID.test(v) ? v : null);

export default function NotificationsRoute() {
  // ?tab=invitations survives a reload and gives Back a step inside the module
  // instead of dropping the user straight out of Notifications.
  const [activeTab, setActiveTab] = useUrlState('tab', 'all', {
    allowed: ['all', 'invitations'],
    push: true,
  });
  const { currentUser } = useAuth();
  // No bottom navigation on this page, so nothing is painted under the
  // device's navigation bar: the list runs through it (no-op on the website).
  useSystemBars({ navigation: 'transparent' });
  const {
    notifications,
    unreadCount,
    markAsRead,
    markAllRead,
    fetchNextPage,
    hasNextPage,
    isFetchingNextPage,
    isLoading,
    isFresh
  } = useNotifications();
  // Separate server-filtered feed backing the Invitations tab.
  const inviteFeed = useNotifications({ type: 'ACTIVITY_INVITE' });
  // getUserById was defined as exactly `users[id] || null` over this same map.
  const usersMap = useUsersMap();
  const getUserById = (id) => usersMap[id] || null;
  const navigate = useNavigate();
  const online = useOnlineStatus();
  const loadMoreRef = useRef(null);
  const lastReadBatch = useRef('');
  // State, not a ref: the list's virtualizer needs this element, and a ref is
  // attached AFTER the list's own layout effects have run (children commit
  // first). With cached data nothing re-rendered the list afterwards, so it
  // kept no scroll element and rendered zero rows: the empty screen.
  const [pageEl, setPageEl] = useState(null);

  // Read this visit immediately, including newly delivered rows while it stays open.
  // A batch key prevents a failed request from creating an automatic retry loop.
  // Only on a list this visit fetched: the installed app paints a restored
  // snapshot (possibly days old) first, and marking from it would mark newer,
  // unseen notifications read on the server.
  useEffect(() => {
    if (isLoading || !isFresh) return;
    const unreadIds = notifications.filter(n => !n.read && !n.readAt).map(n => n.id).join(',');
    const batch = `${unreadCount}:${unreadIds}`;
    if ((unreadCount > 0 || unreadIds) && batch !== lastReadBatch.current) {
      lastReadBatch.current = batch;
      markAllRead();
    }
  }, [notifications, unreadCount, isLoading, isFresh, markAllRead]);

  // Infinite scroll trigger for loading chunks
  useEffect(() => {
    if (!loadMoreRef.current || !hasNextPage || isFetchingNextPage || activeTab === 'invitations') return;

    const observer = new IntersectionObserver(
      (entries) => {
        if (entries[0].isIntersecting) {
          fetchNextPage();
        }
      },
      { rootMargin: '200px' }
    );

    observer.observe(loadMoreRef.current);
    return () => observer.disconnect();
  }, [hasNextPage, isFetchingNextPage, fetchNextPage, activeTab]);


  const queryClient = useQueryClient();
  const loadedNotifications = notifications;

  const { data: pendingInvitations = [] } = useQuery({
    queryKey: ['activity-pending-invitations'],
    queryFn: () => activitiesApi.getPendingInvitations(),
    staleTime: 10_000,
    enabled: !!currentUser?.id,
  });

  // The Invitations tab pages over ACTIVITY_INVITE notifications on the SERVER
  // (`type=ACTIVITY_INVITE`), not over whatever invite rows happen to be inside
  // the first pages of the main feed.
  //
  // The pending-invitations endpoint cannot back this tab: it is pending-only by
  // definition, so an invite vanished from it the instant it was answered — the
  // original bug. The notification row is the persisted record of the invite AND
  // its outcome, so it is the only source that can show accepted / declined /
  // cancelled / expired. Filtering server-side (rather than merging two lists on
  // the client) means paging, refresh and every client agree, and the database
  // stays the single source of truth.
  //
  // Pending invitations with no notification row at all — an invite whose
  // notification the user deleted — are still merged in so nothing actionable
  // is unreachable.
  // Invites answered in this session: invitationId -> { status, activityId, row }.
  // Cleared on failure; superseded by the server's own value once it lands.
  const [settledInvites, setSettledInvites] = useState({});

  const inviteNotifications = useMemo(
    () => (inviteFeed.notifications || []).map(inviteFromNotification),
    [inviteFeed.notifications],
  );

  const invitations = useMemo(() => {
    const rows = [];
    const seenActivities = new Set();

    for (const inv of inviteNotifications) {
      if (!inv.activityId || seenActivities.has(inv.activityId)) continue;
      seenActivities.add(inv.activityId);
      rows.push(inv);
    }

    for (const inv of pendingInvitations) {
      if (seenActivities.has(inv.activityId)) continue;
      seenActivities.add(inv.activityId);
      rows.push(inv);
    }

    // Answers taken in THIS session are applied last and win.
    //
    // Neither source can be relied on to carry the answer back immediately: the
    // pending endpoint drops the invite the moment it stops being pending, and
    // the notification row is written asynchronously. Without this overlay the
    // row either flipped back to Pending on the next refetch or disappeared
    // outright — which is what made Accept/Decline look like it did nothing.
    // The overlay only ever reflects an answer the server has confirmed (or is
    // confirming), and it is dropped again if the request fails.
    const withAnswers = rows.map(row => {
      const settled =
        settledInvites[row.id] ||
        Object.values(settledInvites).find(s => s.activityId && s.activityId === row.activityId);
      if (!settled) return row;
      // The overlay fills a gap, it does not override the server: once the row
      // carries a terminal status of its own (the answer came back, or the host
      // cancelled in the meantime) that value wins.
      if (resolveInviteStatus(row) !== INVITE_STATUS.PENDING) return row;
      // Copied, never mutated — `row` may be an object owned by the query cache.
      return { ...row, lifecycleStatus: settled.status };
    });

    const known = new Set(withAnswers.map(r => r.id));
    for (const [invitationId, settled] of Object.entries(settledInvites)) {
      // Both sources have already let go of it; keep the row itself so the
      // outcome stays on screen rather than vanishing mid-interaction.
      if (!known.has(invitationId) && settled.row) {
        withAnswers.push({ ...settled.row, lifecycleStatus: settled.status });
      }
    }

    return withAnswers.sort(
      (a, b) => new Date(b.createdAt || 0).getTime() - new Date(a.createdAt || 0).getTime(),
    );
  }, [inviteNotifications, pendingInvitations, settledInvites]);

  // Answering an invite settles it in place: the row STAYS on screen and flips
  // to Accepted / Declined on the click, matching what the server is about to
  // persist on the same notification.
  //
  // The row is never removed from anything here. It is recorded in
  // `settledInvites` (which the list memo applies over both sources) and
  // patched into every notification cache entry, so the outcome shows whether
  // the row came from the notification feed or from the pending endpoint.
  const settleInvitationOptimistically = async (invitationId, nextStatus) => {
    await queryClient.cancelQueries({ queryKey: ['activity-pending-invitations'] });
    await queryClient.cancelQueries({ queryKey: ['notifications'] });

    const previousPending = queryClient.getQueryData(['activity-pending-invitations']);
    // Every ['notifications', ...] entry, not just the main feed — the
    // Invitations tab has its own, and restoring only one would leave the two
    // disagreeing after a failure.
    const previousNotifications = queryClient.getQueriesData({ queryKey: ['notifications'] });

    const row = invitations.find(i => i.id === invitationId) || null;
    setSettledInvites(prev => ({
      ...prev,
      [invitationId]: { status: nextStatus, activityId: row?.activityId, row },
    }));

    patchInviteNotification(queryClient, {
      invitationId,
      activityId: row?.activityId,
      status: nextStatus,
    });

    return { previousPending, previousNotifications, invitationId };
  };

  const restoreInvitations = (_err, _vars, ctx) => {
    if (ctx?.previousPending !== undefined) {
      queryClient.setQueryData(['activity-pending-invitations'], ctx.previousPending);
    }
    for (const [key, data] of ctx?.previousNotifications || []) {
      queryClient.setQueryData(key, data);
    }
    // The answer did not stick, so the row goes back to offering the choice.
    if (ctx?.invitationId) {
      setSettledInvites(prev => {
        const next = { ...prev };
        delete next[ctx.invitationId];
        return next;
      });
    }
    showToast('Something went wrong. Please try again.', 'error');
  };

  const acceptMutation = useGuardedMutation(useMutation({
    mutationFn: (invitationId) => activitiesApi.acceptInvitation(invitationId),
    onMutate: (invitationId) => settleInvitationOptimistically(invitationId, INVITE_STATUS.ACCEPTED),
    onError: restoreInvitations,
    // Accepting already performs the join server-side, so the user lands on the
    // activity as a participant — there is no second "I'm in" step. The detail
    // entry is refetched BEFORE navigating so the page cannot paint from a
    // pre-join cached copy and offer to join an activity the user is already
    // in. A failed acceptance never reaches here, so it never redirects.
    onSuccess: async (res) => {
      queryClient.invalidateQueries({ queryKey: ['activities'] });
      queryClient.invalidateQueries({ queryKey: ['notifications'] });
      const activityId = res?.activityId;
      if (!activityId) return;

      // Bounded: a slow or failing refetch must not strand the user on the
      // notifications page — the detail page revalidates on mount anyway.
      await queryClient
        .fetchQuery({
          queryKey: ['activity', activityId],
          queryFn: () => activitiesApi.getById(activityId),
        })
        .catch(() => {});

      navigate(`/crew/${activityId}`, { state: { from: '/notifications' } });
    },
    onSettled: () => {
      queryClient.invalidateQueries({ queryKey: ['activity-pending-invitations'] });
    },
  }), 'action');

  const declineMutation = useGuardedMutation(useMutation({
    mutationFn: (invitationId) => activitiesApi.declineInvitation(invitationId),
    onMutate: (invitationId) => settleInvitationOptimistically(invitationId, INVITE_STATUS.DECLINED),
    onError: restoreInvitations,
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['notifications'] });
    },
    onSettled: () => {
      queryClient.invalidateQueries({ queryKey: ['activity-pending-invitations'] });
    },
  }), 'action');

  const [readInvitations, setReadInvitations] = useState(() => {
    try {
      return JSON.parse(localStorage.getItem('read_invitations') || '[]');
    } catch {
      return [];
    }
  });

  const handleInvClick = (inv) => {
    const actId = inv.activityId || inv.id;
    if (!readInvitations.includes(inv.id)) {
      const updated = [...readInvitations, inv.id];
      setReadInvitations(updated);
      localStorage.setItem('read_invitations', JSON.stringify(updated));
    }
    navigate(`/crew/${actId}`, { state: { activity: inv, from: '/notifications' } });
  };

  // Auto-mark all invitations as read the moment the user opens the tab
  useEffect(() => {
    if (activeTab !== 'invitations' || invitations.length === 0) return;
    const unread = invitations.filter(i => !readInvitations.includes(i.id));
    if (unread.length === 0) return;
    const updated = [...new Set([...readInvitations, ...unread.map(i => i.id)])];
    setReadInvitations(updated);
    localStorage.setItem('read_invitations', JSON.stringify(updated));
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [activeTab, invitations]);

  const error = null;
  const retry = () => {};

  const handleClick = useCallback((notif) => {
    // A grouped row stands for several notifications; opening it reads them
    // all. Only the unread ones are sent, so re-opening costs nothing.
    if (Array.isArray(notif.groupIds)) {
      for (const id of notif.groupIds) {
        const member = loadedNotifications?.find((m) => m.id === id);
        if (!member || !(member.read === true || member.readAt)) markAsRead(id);
      }
    } else {
      markAsRead(notif.id);
    }

    const type = (notif.type || '').toUpperCase();
    const actorUsername = notif.actor?.username || notif.metadata?.username || notif.targetUsername;
    const postId = notif.metadata?.postId || (notif.entityType === 'POST' ? notif.entityId : null) || notif.postId;
    const commentId = notif.metadata?.commentId || (notif.entityType === 'COMMENT' ? notif.entityId : null) || notif.commentId;

    // Moderation notices route by what still exists.
    //
    // A removal notice must NOT open the content it is about — that content is
    // exactly what was just deleted, so the link lands on a not-found page and
    // reads as a second failure on top of the bad news. The community is the
    // thing that still exists and the place the decision came from.
    const systemKind = notif.metadata?.kind;
    if (systemKind === 'content_removed' || systemKind === 'moderation_warning' || systemKind === 'moderator_promotion') {
      const communityId = safeId(notif.metadata?.communityId);
      if (communityId) {
        navigate(`/communities/${communityId}`, { state: { from: '/notifications' } });
      }
      // A personal post removed by no community has nowhere useful to go, so
      // the row stays put rather than bouncing the reader somewhere arbitrary.
      return;
    }

    switch (type) {
      // Someone asked to follow the (private) recipient: answered on its own page.
      case 'FOLLOW_REQUEST':
        navigate('/notifications/follow-requests', { state: { from: '/notifications' } });
        break;

      case 'FOLLOW':
      case 'FOLLOW_ACCEPTED':
        if (actorUsername) {
          navigate(`/profile/${actorUsername}`, { state: { from: '/notifications' } });
        } else if (notif.entityId) {
          navigate(`/profile/${notif.entityId}`, { state: { from: '/notifications' } });
        }
        break;

      case 'LIKE':
      case 'POST_LIKE':
        if (postId) {
          navigate(`/post/${postId}`, { state: { from: '/notifications' } });
        } else if (notif.entityId) {
          navigate(`/post/${notif.entityId}`, { state: { from: '/notifications' } });
        }
        break;

      case 'COMMENT':
      case 'COMMENT_LIKE':
        if (postId && commentId) {
          navigate(`/post/${postId}#comment-${commentId}`, { state: { from: '/notifications' } });
        } else if (postId) {
          navigate(`/post/${postId}`, { state: { from: '/notifications' } });
        } else if (notif.entityId) {
          navigate(`/post/${notif.entityId}`, { state: { from: '/notifications' } });
        }
        break;

      case 'MENTION':
        if (postId && commentId) {
          navigate(`/post/${postId}#comment-${commentId}`, { state: { from: '/notifications' } });
        } else if (postId) {
          navigate(`/post/${postId}`, { state: { from: '/notifications' } });
        } else if (notif.metadata?.conversationId || notif.convId) {
          navigate(`/messages/${notif.metadata?.conversationId || notif.convId}`, { state: { from: '/notifications' } });
        } else if (notif.entityId) {
          navigate(`/post/${notif.entityId}`, { state: { from: '/notifications' } });
        }
        break;

      case 'MESSAGE':
        // `chatType` decides the surface. An Instant Match message belongs to
        // the Instant Match overlay, not to Messages — routing it by
        // conversation id sent the user into a section that conversation is
        // deliberately not listed in, and made the temporary match look like a
        // normal thread. The overlay resolves the user's live session itself,
        // which is why no id is needed (and why none is sent).
        if (isInstantChatNotification(notif)) {
          requestOpenInstantMatchChat();
        } else if (notif.entityId) {
          navigate(`/messages/${notif.entityId}`, { state: { from: '/notifications' } });
        }
        break;

      // Someone joined the recipient's activity — open that activity.
      case 'JOIN_REQUEST':
      case 'ACTIVITY_JOIN': {
        const activityId = notif.entityId || notif.metadata?.activityId;
        if (activityId) {
          navigate(`/crew/${activityId}`, { state: { from: '/notifications' } });
        }
        break;
      }

      case 'ACTIVITY_INVITE':
        setActiveTab('invitations');
        break;

      // Someone joined, or asked to join, a community the recipient runs.
      // The community page shows join requests to those allowed to review
      // them, and its own not-found state if the community is gone.
      case 'COMMUNITY_JOIN':
      case 'COMMUNITY_JOIN_REQUEST': {
        const communityId = safeId(notif.entityId || notif.metadata?.communityId);
        if (communityId) {
          navigate(`/communities/${communityId}`, { state: { from: '/notifications' } });
        }
        break;
      }

      default:
        if (actorUsername) {
          navigate(`/profile/${actorUsername}`, { state: { from: '/notifications' } });
        } else if (postId) {
          navigate(`/post/${postId}`, { state: { from: '/notifications' } });
        } else {
          navigate('/home', { replace: true });
        }
        break;
    }
  }, [markAsRead, navigate, setActiveTab, loadedNotifications]);

  const groupedNotifications = useMemo(() => {
    if (!loadedNotifications) return [];
    const groups = {
      today: [],
      yesterday: [],
      thisWeek: [],
      earlier: []
    };

    const now = Date.now();
    const oneDay = 24 * 60 * 60 * 1000;

    loadedNotifications.forEach(notif => {
      if (notif.type === 'ACTIVITY_INVITE') return;

      // For MVP, created_at comes as string from backend, parse to ms
      const createdAtMs = new Date(notif.createdAt).getTime();
      const diff = now - createdAtMs;
      if (diff < oneDay) {
        groups.today.push(notif);
      } else if (diff < 2 * oneDay) {
        groups.yesterday.push(notif);
      } else if (diff < 7 * oneDay) {
        groups.thisWeek.push(notif);
      } else {
        groups.earlier.push(notif);
      }
    });

    // Within each section, likes on one post, follows, etc. collapse into one
    // row ("Asha and 4 others liked your post"). See groupNotifications.
    return [
      { title: 'Today', key: 'today', items: groupNotifications(groups.today) },
      { title: 'Yesterday', key: 'yesterday', items: groupNotifications(groups.yesterday) },
      { title: 'This week', key: 'thisWeek', items: groupNotifications(groups.thisWeek) },
      { title: 'Earlier', key: 'earlier', items: groupNotifications(groups.earlier) }
    ].filter(g => g.items.length > 0);
  }, [loadedNotifications]);

  // The tab badge counts only invites that still need an answer. A settled row
  // is a record, and badging history would make the number never reach zero.
  const unreadInvCount = invitations.filter(
    i => resolveInviteStatus(i) === INVITE_STATUS.PENDING && !readInvitations.includes(i.id),
  ).length;

  const headerTabs = useMemo(() => [
    { id: 'all', label: 'All notifications' },
    { 
      id: 'invitations', 
      label: (
        <span style={{ display: 'inline-flex', alignItems: 'center', gap: '0.35rem' }}>
          Invitations
          {unreadInvCount > 0 && (
            <span className={styles.tabBadge} aria-label="Unread invitations" />
          )}
        </span>
      )
    }
  ], [unreadInvCount]);

  /*
   * Both lists, because the header's two tabs are backed by two queries and a
   * pull is a request to refresh THIS SCREEN, not whichever tab is on top.
   *
   * `invalidateQueries`, NOT `resetQueries`.
   *
   * Reset DISCARDS the cached data, which makes the screen fall back to its
   * loading state. On this screen that meant the skeleton early-return fired,
   * which unmounted the <PullToRefresh> wrapper itself — so the content the
   * user had just pulled down was destroyed mid-gesture and replaced by a
   * skeleton sitting at offset zero. That is the snap: not the spinner moving,
   * but the page underneath it being thrown away and rebuilt.
   *
   * Invalidate keeps the current data on screen and refetches behind it, which
   * is what a pull-to-refresh is supposed to look like anyway — the list stays
   * put and updates in place.
   */
  const handleRefresh = useCallback(
    () =>
      Promise.all([
        queryClient.invalidateQueries({ queryKey: ['notifications'] }),
        queryClient.invalidateQueries({ queryKey: ['activity-pending-invitations'] }),
        queryClient.invalidateQueries({ queryKey: FOLLOW_REQUESTS_KEY }),
      ]),
    [queryClient],
  );

  return (
    <PullToRefresh onRefresh={handleRefresh}>
      <main className="centre centre-wide animate-in">
        <div className={styles.page} ref={setPageEl}>
        <div className={styles.headerArea}>
          <PageHeader
            title="Notifications"
            backPath="/home"
            tabs={headerTabs}
            activeTab={activeTab}
            onTabChange={setActiveTab}
          />
        </div>

        <div className={styles.list}>
          {(activeTab === 'invitations' ? inviteFeed.isLoading : isLoading) ? (
            <NotificationsLoading
              label={activeTab === 'invitations' ? 'Loading invitations' : 'Loading notifications'}
            />
          ) : !online && (activeTab === 'invitations' ? invitations.length === 0 : notifications.length === 0) ? (
            // Offline with nothing saved: not an empty "all caught up" list.
            <OfflineState message="Your notifications will load when you are back online." />
          ) : error ? (
            <ErrorState onRetry={retry} />
          ) : activeTab === 'invitations' ? (
            <InvitationList
              invitations={invitations}
              readInvitations={readInvitations}
              onAccept={(invId) => acceptMutation.mutate(invId)}
              onDecline={(invId) => declineMutation.mutate(invId)}
              busyInvitationId={
                acceptMutation.isPending
                  ? acceptMutation.variables
                  : declineMutation.isPending
                    ? declineMutation.variables
                    : null
              }
              onNavigateHost={(hostId) => navigate(`/profile/${getUserById(hostId)?.username || hostId}`)}
              onViewActivity={handleInvClick}
              pageStyles={styles}
            />
          ) : (
            <>
            <FollowRequestsRow />
            {/* The contextual push opt-in: here, never on app load. */}
            <PushOptInCard />
            <NotificationList
              groupedNotifications={groupedNotifications}
              timeAgo={timeAgo}
              onNotifClick={handleClick}
              pageStyles={styles}
              scrollElement={pageEl}
            />
            </>
          )}
          {activeTab === 'invitations' && inviteFeed.hasNextPage && (
            <div style={{ padding: '0.5rem 0' }}>
              <button
                onClick={() => inviteFeed.fetchNextPage()}
                disabled={inviteFeed.isFetchingNextPage}
                style={{
                  width: '100%',
                  padding: '0.75rem',
                  margin: '1rem 0',
                  background: 'var(--color-bg-white)',
                  border: '1px solid var(--color-border)',
                  borderRadius: '8px',
                  color: 'var(--color-text-main)',
                  fontWeight: 600,
                  cursor: 'pointer',
                  textAlign: 'center',
                }}
              >
                {/* The label stays in the layout (hidden) under the spinner, so
                    the button keeps its size while the next page loads. */}
                <span
                  style={{
                    display: 'inline-grid',
                    placeItems: 'center',
                  }}
                >
                  <span
                    style={{
                      gridArea: '1 / 1',
                      visibility: inviteFeed.isFetchingNextPage ? 'hidden' : 'visible',
                    }}
                  >
                    Load more
                  </span>
                  {inviteFeed.isFetchingNextPage && (
                    <span
                      className="spinner"
                      role="status"
                      aria-label="Loading more invitations"
                      style={{ gridArea: '1 / 1', '--spinner-track-color': 'rgba(127, 127, 127, 0.25)' }}
                    />
                  )}
                </span>
              </button>
            </div>
          )}
          {activeTab !== 'invitations' && isFetchingNextPage && !isLoading && (
            <div role="status" aria-live="polite" aria-label="Loading more notifications">
              <span
                className="spinner"
                style={{
                  display: 'block',
                  margin: '1rem auto',
                }}
                aria-hidden="true"
              />
            </div>
          )}
          {activeTab !== 'invitations' && hasNextPage && (
            <div ref={loadMoreRef} style={{ padding: '0.5rem 0' }}>
              {!isFetchingNextPage && (
                <button
                  onClick={() => fetchNextPage()}
                  style={{
                    width: '100%',
                    padding: '0.75rem',
                    margin: '1rem 0',
                    background: 'var(--color-bg-white)',
                    border: '1px solid var(--color-border)',
                    borderRadius: '8px',
                    color: 'var(--color-text-main)',
                    fontWeight: 600,
                    cursor: 'pointer',
                    textAlign: 'center',
                    transition: 'all 0.2s',
                  }}
                >
                  Load more
                </button>
              )}
            </div>
          )}
        </div>
        </div>
      </main>
    </PullToRefresh>
  );
}
