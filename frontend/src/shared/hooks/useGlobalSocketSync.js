import { useEffect, useRef } from 'react';
import { mergePollCounts } from '@features/feed/utils/pollView';
import { useQueryClient } from '@tanstack/react-query';
import { useGlobalSocketStore } from '../stores/useGlobalSocketStore';
import { applyRemoteLike } from '../utils/likeSync';
import { goneContent } from '@shared/api/apiClient';
import { postLikeKey, writePostLike } from '@features/feed/hooks/useLikePost';
import { commentLikeKey, writeCommentLike } from '@features/feed/hooks/useLikeComment';
import { useAuth } from '../context/AuthContext';
import { showToast } from '../utils/toast';
import { useConversations } from './useMessages';
import { markNotificationListsStale } from './useNotifications';
import { PROFILE_KEYS, persistCachedProfile } from './useProfile';
import { toggleRegistry } from '../utils/mutationRegistry';
import { FOLLOW_REQUESTED, readFollowState, writeServerFollowState } from '../utils/followState';
import { propagateUserMedia } from '../utils/propagateUserMedia';
import { isPostListQuery } from '../../features/feed/utils/postCache';
import {
  applyMembershipEvent,
  patchCommunityInLists,
  patchCommunityDetail,
  patchCommunityMemberRole,
  bumpCommunityPostCount,
} from '@shared/utils/communityCache';

import { bindOutbox, noteSocketConnected, wakeOutbox } from '../../features/messages/shared/utils/outboxClient';
import { applyServerMessages } from '../../features/messages/shared/utils/messageSync';

/** Where the last completed catch-up's server time is kept. Session-scoped. */
export const LAST_SYNC_KEY = 'meetifyy_last_socket_sync';

/**
 * Pages of missed messages fetched one by one before falling back to a full
 * refetch. The server sends 200 a page and allows 10 catch-up calls a minute,
 * shared with joining rooms, so five keeps a reconnect well inside that.
 */
const CATCHUP_MAX_PAGES = 5;

/** An unanswered catch-up is a failure, not a wait that never ends. */
const CATCHUP_ACK_TIMEOUT_MS = 15_000;

/** Backoff for a catch-up that failed while still connected. */
const CATCHUP_RETRY_BASE_MS = 5_000;
const CATCHUP_RETRY_MAX_MS = 120_000;

/** Least time between two catch-ups started by a resume or `online`. */
const RESUME_SYNC_MIN_GAP_MS = 15_000;

/** How long away before a reconnect refetches the chat on screen. */
const CHAT_REFRESH_AFTER_MS = 60_000;

function emitCatchup(socket, payload) {
  return new Promise((resolve) => {
    socket.timeout(CATCHUP_ACK_TIMEOUT_MS).emit('message:catchup', payload, (err, res) => {
      resolve(err ? null : res);
    });
  });
}

/**
 * True the first time an event is seen. A community event addressed to one
 * person also reaches them through the community's room when they have it
 * open, so the same event can arrive twice; the copies share a timestamp.
 */
const seenEvents = new Set();
function firstDelivery(event) {
  const key = `${event?.type}:${event?.timestamp}:${JSON.stringify(event?.data ?? null)}`;
  if (seenEvents.has(key)) return false;
  seenEvents.add(key);
  if (seenEvents.size > 200) seenEvents.delete(seenEvents.values().next().value);
  return true;
}

export function useGlobalSocketSync() {
  const queryClient = useQueryClient();
  const socket = useGlobalSocketStore((s) => s.socket);
  const isConnected = useGlobalSocketStore((s) => s.isConnected);
  const { currentUser } = useAuth();
  const { conversations } = useConversations();
  const conversationsRef = useRef(conversations);
  // Whether this mount has been connected before, so a reconnect can refresh
  // what only arrives as a push; and a guard against two catch-ups at once.
  const connectedBeforeRef = useRef(false);
  const catchupRunningRef = useRef(false);
  const catchupRerunRef = useRef(false);
  const catchupRetryRef = useRef(undefined);
  const catchupAttemptRef = useRef(0);
  const runCatchupRef = useRef(null);
  const unmountedRef = useRef(false);
  useEffect(() => {
    unmountedRef.current = false;
    return () => {
      unmountedRef.current = true;
      clearTimeout(catchupRetryRef.current);
    };
  }, []);

  // Keep ref in sync so the reconnect handler always sees the latest conversations
  useEffect(() => {
    conversationsRef.current = conversations;
  }, [conversations]);

  // 1. Join Conversation Rooms & Flush Offline Queue on connect/reconnect
  useEffect(() => {
    if (!socket || !isConnected) return;

    const syncOnConnect = () => {
      const convs = conversationsRef.current;
      if (convs && convs.length > 0) {
        const conversationIds = [];
        convs.forEach((c) => {
          if (c.id) conversationIds.push(c.id);
          if (c.publicId && c.publicId !== c.id) conversationIds.push(c.publicId);
          if (c.internalId && c.internalId !== c.id && c.internalId !== c.publicId) {
            conversationIds.push(c.internalId);
          }
        });

        const unique = [...new Set(conversationIds.filter(Boolean))];
        if (unique.length > 0) {
          socket.emit('conversation:join_rooms', { conversationIds: unique });
        }
      }

      // Messages sent while the connection was down, or cut off by it, go out
      // now, in order, without waiting out a backoff set for the old
      // connection (see features/messages/shared/utils/outbox.js). The socket
      // is fresh, so a half-open verdict on the last one no longer applies.
      bindOutbox(queryClient);
      noteSocketConnected();
      void wakeOutbox();

      void runCatchup();

      // Everything below arrives only as a push, so an event sent while this
      // socket was down is simply gone. The first connect of this mount has
      // nothing to recover; every later one refreshes what may have changed:
      // notifications and the unread badge, group membership, and the chat on
      // screen (edits, deletes and reactions are not part of catch-up).
      // Everything below arrives only as a push, so ANY disconnect, however
      // short, can have missed some: a notification, the unread badge, a group
      // change. These are single cheap requests, refetched on every reconnect.
      // Only the open chat waits for a real absence: it refetches every page
      // it has loaded, and edits, deletes and reactions are all that catch-up
      // does not bring.
      if (connectedBeforeRef.current) {
        queryClient.invalidateQueries({ queryKey: ['notifications'] });
        queryClient.invalidateQueries({ queryKey: ['groupDetails'] });
        const away = Date.now() - (useGlobalSocketStore.getState().lastDisconnectAt || Date.now());
        if (away > CHAT_REFRESH_AFTER_MS) {
          queryClient.invalidateQueries({ queryKey: ['messages'], refetchType: 'active' });
        }
      }
      connectedBeforeRef.current = true;
    };

    /**
     * Fetches the messages missed while disconnected, all of them.
     *
     * Previously one request returned at most 100 and the sync point was then
     * moved to this device's clock, whatever the answer, so a long absence
     * lost everything past the first 100, a failed or rate-limited request
     * lost the whole window, and a message committed a moment after the query
     * was skipped. Now it pages until the server says it is done, stores the
     * SERVER's `syncedAt`, and leaves the sync point alone when anything fails
     * (the next connect retries the same window). Past `CATCHUP_MAX_PAGES` the
     * gap is too large to replay message by message, so the chats are
     * refetched from history instead.
     */
    const runCatchup = async () => {
      // One at a time, but never dropped: a connect that lands while an
      // earlier catch-up is still waiting on its ack (a reconnect seconds
      // after a drop) asks for another run once that one finishes.
      if (catchupRunningRef.current) {
        catchupRerunRef.current = true;
        return;
      }
      catchupRunningRef.current = true;
      clearTimeout(catchupRetryRef.current);
      let succeeded = false;
      try {
        const since = localStorage.getItem(LAST_SYNC_KEY)
          || new Date(Date.now() - 5 * 60 * 1000).toISOString();
        let after;
        let syncedAt = null;
        let complete = false;
        for (let page = 0; page < CATCHUP_MAX_PAGES; page += 1) {
          const res = await emitCatchup(socket, after ? { since, after } : { since });
          if (res?.status !== 'ok' || !Array.isArray(res.messages)) return;
          catchupAttemptRef.current = 0;
          applyCatchupMessages(res.messages);
          // The first page's server time: the overlap the server re-reads
          // covers anything committed while the later pages were fetched.
          if (syncedAt === null) syncedAt = typeof res.syncedAt === 'string' ? res.syncedAt : '';
          if (!res.hasMore || !res.cursor) {
            complete = true;
            break;
          }
          after = res.cursor;
        }
        if (!complete) queryClient.invalidateQueries({ queryKey: ['messages'] });
        // Unconditionally: a read, a clear or a leave elsewhere changes the
        // list without any new message to carry it, and a disconnect of any
        // length can have missed that event.
        queryClient.invalidateQueries({ queryKey: ['conversations'] });
        // A server that predates paging sends no `syncedAt`; its single page
        // is all it can give, so this device's clock is the best there is.
        localStorage.setItem(LAST_SYNC_KEY, syncedAt || new Date().toISOString());
        succeeded = true;
      } catch {
        // Storage or socket failure: keep the old sync point and retry below.
      } finally {
        catchupRunningRef.current = false;
        // Gone (signed out, unmounted) while the ack was outstanding: no
        // rerun and no retry timer outliving it.
        const gone = unmountedRef.current;
        // Through the ref: by now a reconnect may have replaced this closure.
        if (gone) {
          catchupRerunRef.current = false;
        } else if (catchupRerunRef.current) {
          catchupRerunRef.current = false;
          void runCatchupRef.current?.();
        } else if (!succeeded) {
          // Refused (rate limited), timed out, or failed. Waiting for the next
          // connect could mean hours on a steady connection, with closed chats
          // and the list missing messages all that time. Retry with backoff
          // while connected; each attempt resumes from the same sync point.
          const attempt = catchupAttemptRef.current;
          catchupAttemptRef.current = attempt + 1;
          const delay = Math.min(CATCHUP_RETRY_MAX_MS, CATCHUP_RETRY_BASE_MS * 2 ** attempt);
          catchupRetryRef.current = setTimeout(() => {
            if (useGlobalSocketStore.getState().socket?.connected) void runCatchupRef.current?.();
          }, delay);
        }
      }
    };
    runCatchupRef.current = runCatchup;

    // Into every cached history of each message's chat, under all its
    // aliases (messageSync.js). Catch-up used to write only under the id on
    // the message, which no open chat reads.
    const applyCatchupMessages = (messages) => {
      applyServerMessages(queryClient, messages);
    };

    syncOnConnect();

    // Re-sync on every reconnect
    socket.on('connect', syncOnConnect);

    // Back from the background, or the network came back, while the socket
    // still says it is connected. Events emitted while the app was suspended
    // or the link was half-dead may never arrive (Socket.IO is at most once,
    // and a dead TCP link is only noticed at the next ping timeout), so the
    // database is asked directly. Throttled: the server allows a few
    // catch-ups a minute, shared with reconnects.
    // syncOnConnect above has just run one.
    let lastResumeSyncAt = Date.now();
    const syncOnResume = () => {
      if (typeof document !== 'undefined' && document.visibilityState === 'hidden') return;
      if (!socket.connected) return; // the reconnect runs its own sync
      const now = Date.now();
      if (now - lastResumeSyncAt < RESUME_SYNC_MIN_GAP_MS) return;
      lastResumeSyncAt = now;
      void runCatchup();
    };
    document.addEventListener('visibilitychange', syncOnResume);
    window.addEventListener('online', syncOnResume);

    // Periodic heartbeat to maintain presence active status
    const heartbeatInterval = setInterval(() => {
      if (socket.connected) {
        socket.emit('presence:heartbeat');
      }
    }, 25000);

    return () => {
      socket.off('connect', syncOnConnect);
      document.removeEventListener('visibilitychange', syncOnResume);
      window.removeEventListener('online', syncOnResume);
      clearInterval(heartbeatInterval);
      clearTimeout(catchupRetryRef.current);
    };
  }, [socket, isConnected, queryClient]);

  // 2. Global domain event listener (follow/unfollow, etc.)
  useEffect(() => {
    if (!socket || !currentUser) return;

    const handleDomainEvent = (event) => {
      if (!event || !event.type) return;

      switch (event.type) {
        case 'follow.created':
        case 'follow.deleted': {
          const { followerId, followingUsername, followerStats, targetStats } = event.data;
          const isFollowing = event.type === 'follow.created';
          const isCurrentUserFollower = followerId === currentUser.id;
          const cleanTarget = followingUsername?.toLowerCase();
          const cleanCurrent = currentUser?.username?.toLowerCase();

          // Check if current user has an active optimistic toggle pending
          const entityKey = `follow:${cleanTarget}`;
          const hasPendingLocalIntent = toggleRegistry.isPending(entityKey);

          // Skip websocket state overwrite if current user triggered this and is mid-toggle
          if (isCurrentUserFollower && hasPendingLocalIntent) {
            break;
          }

          if (cleanTarget) {
            queryClient.setQueryData(PROFILE_KEYS.byUsername(cleanTarget), (old) => {
              if (!old) return old;
              const newFollowers = targetStats?.followersCount ?? old.stats?.followers ?? old.followersCount ?? 0;
              return {
                ...old,
                followersCount: newFollowers,
                stats: {
                  ...old.stats,
                  followers: newFollowers,
                },
                ...(isCurrentUserFollower ? { isFollowing, followRequested: false } : {}),
              };
            });
            // The saved copy IndexedDB rehydrates from must move with the
            // in-memory one, or a reload shows Follow/Requested for an
            // account whose request was just accepted. (No-op if uncached.)
            persistCachedProfile(queryClient, cleanTarget);
          }

          // A private account answered the viewer's request: Requested becomes
          // Following on every button for it, at once. Only that transition is
          // written here -- the button's state is otherwise set by the viewer's
          // own taps, and an echo of one arriving late must not overwrite it.
          // (A pending local toggle was ruled out at the top of this case.)
          if (isFollowing && isCurrentUserFollower && cleanTarget
            && readFollowState(queryClient, cleanTarget) === FOLLOW_REQUESTED) {
            writeServerFollowState(queryClient, cleanTarget, true, Date.now());
          }

          if (isCurrentUserFollower && cleanCurrent) {
            queryClient.setQueryData(PROFILE_KEYS.byUsername(cleanCurrent), (old) => {
              if (!old) return old;
              const newFollowing = followerStats?.followingCount ?? old.stats?.following ?? old.followingCount ?? 0;
              return {
                ...old,
                followingCount: newFollowing,
                stats: {
                  ...old.stats,
                  following: newFollowing,
                },
              };
            });
            persistCachedProfile(queryClient, cleanCurrent);
            // Stale, not refetched — this branch only runs for the viewer's
            // OWN follow action (see `isCurrentUserFollower` above), so it is
            // the socket echo of something the local optimistic update has
            // already applied. Refetching here removed the row the viewer had
            // just unfollowed from an open Following list, whenever the echo
            // landed after the toggle registry had released its intent — the
            // same disappearance as the mutation's own invalidation, arriving
            // by a different route and only sometimes, which is what made it
            // look intermittent.
            queryClient.invalidateQueries({ queryKey: ['following', cleanCurrent], refetchType: 'none' });
            queryClient.invalidateQueries({ queryKey: ['followers', cleanTarget], refetchType: 'none' });
          }
          break;
        }

        case 'user.updated': {
          // Someone changed their avatar or cover. The same in-place patch the
          // owner's own device runs, so every payload that inlines their image
          // — post authors, comment authors, chat participants, member lists,
          // invite and share pickers — updates at the next paint instead of
          // whenever each query next refetches.
          const changed = event.data || {};
          if (changed.id) {
            propagateUserMedia(queryClient, {
              userId: changed.id,
              username: changed.username,
              ...(changed.avatar !== undefined ? { avatar: changed.avatar } : {}),
              ...(changed.cover !== undefined ? { cover: changed.cover } : {}),
              ...(changed.displayName !== undefined ? { displayName: changed.displayName } : {}),
            });
          }
          break;
        }

        // ── Membership ─────────────────────────────────────────────────
        // Patched in place, never refetched. A join or a leave moves a
        // member count, one row of a member list, and — only for the person
        // it happened to — their own join state. Nothing else about the
        // community changes, and nothing about the feed or its posts changes
        // at all.
        //
        // This previously invalidated five query keys AND set the community
        // detail to null first. That null was the flicker: CommunityView
        // derives `isLoading` from `!comm`, so wiping the cache replaced the
        // whole page with a skeleton on every membership event.
        case 'community.memberJoined':
        case 'community.memberLeft': {
          const data = event.data || event;
          applyMembershipEvent(queryClient, {
            communityId: data.communityId,
            userId: data.userId,
            memberCount: data.memberCount,
            joined: event.type === 'community.memberJoined',
            currentUserId: currentUser?.id,
          });
          break;
        }

        // A role change moves one member's badge. It carries no count, so
        // the detail is patched without touching anything else.
        case 'community.roleUpdated': {
          const data = event.data || event;
          patchCommunityMemberRole(
            queryClient, data.communityId, data.memberId, data.newRole, currentUser?.id,
          );
          break;
        }

        // ── Join requests and ownership ────────────────────────────────
        // These go to the community's room as well as to the person they are
        // about, so everyone else in the room ignores them, and the person
        // (who may be in the room too) is told once.
        case 'community.requestAccepted':
        case 'community.requestDeclined': {
          const data = event.data || event;
          if (!data.communityId || data.userId !== currentUser.id) break;
          if (!firstDelivery(event)) break;
          const accepted = event.type === 'community.requestAccepted';
          const name = typeof data.communityName === 'string' && data.communityName
            ? data.communityName
            : 'the community';
          if (accepted) {
            queryClient.invalidateQueries({ queryKey: ['community', data.communityId] });
            showToast(`You're in! Your request to join ${name} was accepted`, 'success');
          } else {
            // Back to "Request to Join", with the reason it changed.
            patchCommunityDetail(queryClient, data.communityId, { hasPendingRequest: false });
            patchCommunityInLists(queryClient, data.communityId, { hasPendingRequest: false });
            showToast(`Your request to join ${name} was declined`, 'info');
          }
          queryClient.invalidateQueries({ queryKey: ['communities'] });
          break;
        }

        // Who owns the community changed: every viewer's controls depend on it.
        case 'community.ownershipTransferred': {
          const data = event.data || event;
          if (!data.communityId) break;
          queryClient.invalidateQueries({ queryKey: ['community', data.communityId] });
          queryClient.invalidateQueries({ queryKey: ['communities'] });
          if (data.newOwnerId === currentUser.id && firstDelivery(event)) {
            const name = typeof data.communityName === 'string' && data.communityName
              ? data.communityName
              : 'this community';
            showToast(`You're now the owner of ${name}`, 'success');
          }
          break;
        }

        // ── Structural ─────────────────────────────────────────────────
        // A community appearing, disappearing, or being renamed genuinely
        // does change the lists. Still no nulling, and still nothing that
        // puts an open community page into a loading state.
        case 'community.created':
        case 'community.deleted': {
          if (event.type === 'community.deleted') goneContent.add(event.data?.communityId);
          queryClient.invalidateQueries({ queryKey: ['communities'] });
          queryClient.invalidateQueries({ queryKey: ['campus-communities'] });
          break;
        }

        case 'community.updated': {
          const commId = event.data?.communityId || event.communityId;
          const fields = event.data?.community;
          if (commId && fields) {
            // The event carries the updated row, so the name/avatar/cover can
            // be written straight in — no refetch, no loading state.
            patchCommunityInLists(queryClient, commId, {
              name: fields.name,
              avatarKey: fields.avatarKey,
              coverKey: fields.coverKey,
              description: fields.description,
            });
            patchCommunityDetail(queryClient, commId, {
              name: fields.name,
              avatarKey: fields.avatarKey,
              coverKey: fields.coverKey,
              description: fields.description,
            });
          } else {
            queryClient.invalidateQueries({ queryKey: ['communities'] });
          }
          break;
        }

        case 'post.created': {
          // A brand-new post must actually appear, and inserting it surgically
          // would mean replicating the server's ranking/audience scoping — so
          // this is the one feed case where a refetch is warranted. It's marked
          // stale rather than eagerly refetched (refetchType: 'none') so a user
          // actively reading the feed doesn't get it silently reshuffled under
          // them — a pull-to-refresh, the logo or the next launch picks it up.
          const commId = event.data?.communityId || event.communityId;
          queryClient.invalidateQueries({ queryKey: ['posts'], refetchType: 'none' });
          queryClient.invalidateQueries({ queryKey: ['feed'], refetchType: 'none' });
          if (commId) {
            // The community detail is patched, not refetched: only its post
            // count moved, and reloading the whole community for one number
            // is the same pattern that made membership changes flicker.
            bumpCommunityPostCount(queryClient, commId, 1);
            queryClient.invalidateQueries({ queryKey: ['community-posts', commId], refetchType: 'none' });
          }
          break;
        }

        case 'post.deleted': {
          // Deleting needs no refetch — drop the post from every cached list in
          // place. Refetching would reload every loaded feed page and cause a
          // visible scroll jump / flicker. Idempotent: harmless no-op on the
          // device that already removed it optimistically.
          const commId = event.data?.communityId || event.communityId;
          const deletedId = event.data?.postId || event.postId;
          goneContent.add(deletedId);
          if (deletedId) {
            const removePost = (old) => {
              if (!old) return old;
              if (Array.isArray(old)) return old.filter((p) => p?.id !== deletedId);
              if (Array.isArray(old.posts)) return { ...old, posts: old.posts.filter((p) => p?.id !== deletedId) };
              if (old.pages) {
                return {
                  ...old,
                  pages: old.pages.map((page) => {
                    if (Array.isArray(page.posts)) return { ...page, posts: page.posts.filter((p) => p?.id !== deletedId) };
                    if (Array.isArray(page.items)) return { ...page, items: page.items.filter((p) => p?.id !== deletedId) };
                    return page;
                  }),
                };
              }
              return old;
            };
            // One predicate rather than five hardcoded prefixes. The list of
            // caches a post can live in belongs in postCache.js — that module
            // exists precisely because these lists drifted once already, and
            // three copies of it in this file were three chances to drift
            // again. Also one cache scan per event instead of five.
            queryClient.setQueriesData({ predicate: isPostListQuery }, removePost);
            queryClient.removeQueries({ queryKey: ['post', deletedId] });
          }
          if (commId) {
            bumpCommunityPostCount(queryClient, commId, -1);
            queryClient.invalidateQueries({ queryKey: ['community-posts', commId], refetchType: 'none' });
          }
          break;
        }

        case 'comment.created': {
          // A new comment/reply on a post someone is viewing. Insert it into the
          // open post's comment list (deduped by id). Skip our own (the author
          // already applied it optimistically, with a temp id that wouldn't
          // dedupe). Skip replies whose parent isn't loaded yet, so we never
          // promote a reply to a false root in the tree.
          const cPostId = event.data?.postId;
          const newComment = event.data?.comment;
          if (cPostId && newComment?.id && newComment.authorId !== currentUser.id && !goneContent.has(newComment.id)) {
            queryClient.setQueryData(['post', cPostId], (old) => {
              if (!old) return old;
              const existing = old.comments || [];
              if (existing.some((c) => c.id === newComment.id)) return old;
              const parentLoaded = !newComment.parentId || existing.some((c) => c.id === newComment.parentId);
              if (!parentLoaded) return old;
              const currentCount = old.commentsCount !== undefined ? old.commentsCount : (old.commentCount || 0);
              return {
                ...old,
                comments: [...existing, newComment],
                commentCount: currentCount + 1,
                commentsCount: currentCount + 1,
              };
            });
          }
          break;
        }

        case 'comment.deleted': {
          // Scrub the comment to a placeholder in the open post's detail cache
          // (idempotent — harmless if this device already applied it
          // optimistically). Primarily reaches the deleting user's other
          // devices/tabs today; safe no-op everywhere else.
          const cPostId = event.data?.postId;
          const commentId = event.data?.commentId;
          goneContent.add(commentId);
          if (cPostId && commentId) {
            queryClient.setQueryData(['post', cPostId], (old) => {
              if (!old || !Array.isArray(old.comments)) return old;
              let changed = false;
              const comments = old.comments.map((c) => {
                if (c.id !== commentId || c.isDeleted) return c;
                changed = true;
                return {
                  id: c.id,
                  postId: c.postId,
                  parentId: c.parentId,
                  createdAt: c.createdAt,
                  isDeleted: true,
                  deletedByUser: true,
                  text: null,
                  author: null,
                  authorId: null,
                  likeCount: 0,
                  hasLiked: false,
                  isLiked: false,
                  isLikedByMe: false,
                };
              });
              return changed ? { ...old, comments } : old;
            });
          }
          break;
        }

        case 'comment.liked':
        case 'comment.unliked': {
          // Absolute count (and, from this person's other device, the heart),
          // ordered by the server's version: a late or duplicate event is
          // dropped, and someone else's like moves the count without
          // disturbing a like this person has pending. See likeSync.
          const cPostId = event.data?.postId;
          const commentId = event.data?.commentId;
          if (cPostId && commentId) {
            const shown = applyRemoteLike(commentLikeKey(commentId), {
              count: event.data?.likeCount,
              version: event.data?.version,
              liked: event.data?.liked,
              byMe: event.data?.userId === currentUser.id,
            });
            if (shown) writeCommentLike(queryClient, cPostId, commentId, shown);
          }
          break;
        }

        case 'post.liked':
        case 'post.unliked': {
          // Delivered to the author, the liker's own devices and anyone with
          // the post open. Same ordering rules as comments above; never a refetch.
          const likedPostId = event.data?.postId || event.postId;
          if (likedPostId) {
            const shown = applyRemoteLike(postLikeKey(likedPostId), {
              count: event.data?.likeCount,
              version: event.data?.version,
              liked: event.data?.liked,
              byMe: event.data?.userId === currentUser.id,
            });
            if (shown) writePostLike(queryClient, likedPostId, shown);
          }
          break;
        }

        case 'post.pollVoted': {
          const postId = event.data?.postId || event.postId;
          const updatedPoll = event.data?.poll || event.poll;
          if (postId) {
            const updater = (old) => {
              if (!old) return old;
              // The counts only. This merged the whole poll in, and older
              // servers sent it as the VOTER sees it (their option, their
              // myVotes), so everyone else's card showed someone else's vote
              // as their own and could no longer be voted on.
              const updatePost = (p) => {
                if (!p || p.id !== postId || !p.poll) return p;
                return { ...p, poll: mergePollCounts(p.poll, updatedPoll) };
              };
              if (old.id === postId) return updatePost(old);
              if (Array.isArray(old)) return old.map(updatePost);
              if (old.posts && Array.isArray(old.posts)) return { ...old, posts: old.posts.map(updatePost) };
              if (old.pages) {
                return {
                  ...old,
                  pages: old.pages.map(page => {
                    if (page.posts) return { ...page, posts: page.posts.map(updatePost) };
                    if (page.items) return { ...page, items: page.items.map(updatePost) };
                    return page;
                  })
                };
              }
              return old;
            };
            queryClient.setQueriesData({ predicate: isPostListQuery }, updater);
            queryClient.setQueryData(['post', postId], updater);
          }
          break;
        }

        case 'activity.created':
        case 'activity.deleted':
        case 'activity.started':
        case 'activity.updated': {
          // Structural changes: a new activity appeared or was cancelled/edited.
          //
          // `activity.started` is a start-time crossing announced by the server
          // sweep. The open detail page also has its own timer for this, so both
          // paths converge on the same refetch; whichever arrives first wins and
          // the second is a no-op.
          //
          // The comment lives here rather than between the case labels above:
          // an empty case is only allowed to fall through silently when nothing
          // separates it from the previous one, and a comment in that gap reads
          // to no-fallthrough as a possibly-missing `break`.
          const actId = event.data?.id || event.data?.activityId;
          queryClient.invalidateQueries({ queryKey: ['activities'] });
          queryClient.invalidateQueries({ queryKey: ['campus-activities'] });
          queryClient.invalidateQueries({ queryKey: ['saved-activities'] });
          if (actId) {
            queryClient.invalidateQueries({ queryKey: ['activity', actId] });
          }
          break;
        }

        case 'activity.memberJoined':
        case 'activity.memberLeft': {
          // Attendee change from ANOTHER user — the current user's own join/leave is
          // already handled instantly by patchActivity (optimistic update) so we must
          // NOT overwrite that with a stale server response here.
          //
          // Strategy:
          //   1. Only refetch the specific activity detail (needed for the detail page).
          //   2. Skip the full list refetch — it would reset optimistic patches and is
          //      expensive. The list will re-validate on next focus/mount anyway.
          const actId = event.data?.id || event.data?.activityId;
          const eventUserId = event.data?.userId;

          // Guard: if THIS device triggered the event (current user's own action),
          // the optimistic update is already in place. Skip to avoid races.
          const entityKey = `joinActivity:${actId}`;
          const hasPendingLocalIntent = toggleRegistry.isPending(entityKey);
          if (eventUserId === currentUser?.id && hasPendingLocalIntent) {
            break;
          }

          if (actId) {
            // Targeted refetch of just this activity's detail cache.
            // refetchType:'active' means only components currently mounted and using
            // this query will re-fetch — inactive/unmounted ones stay stale.
            queryClient.invalidateQueries({ queryKey: ['activity', actId], refetchType: 'active' });

            // Also patch the list cache in-place with the count change if we know it,
            // so the feed card updates without a full list refetch.
            // The event only tells us +1/-1, not the full member list, so we just
            // increment/decrement slotsFilled and update participants.
            const delta = event.type === 'activity.memberJoined' ? 1 : -1;
            const patchListEntry = (act) => {
              if (!act || act.id !== actId) return act;
              const currentParticipants = Array.isArray(act.participants) ? act.participants : [];
              let newParticipants = currentParticipants;
              if (eventUserId) {
                if (delta > 0 && !currentParticipants.includes(String(eventUserId))) {
                  newParticipants = [...currentParticipants, String(eventUserId)];
                } else if (delta < 0) {
                  newParticipants = currentParticipants.filter(p => String(p) !== String(eventUserId));
                }
              }
              return {
                ...act,
                participants: newParticipants,
                slotsFilled: Math.max(1, (act.slotsFilled || currentParticipants.length) + delta),
              };
            };

            queryClient.setQueriesData({ queryKey: ['activities'] }, (oldData) => {
              if (!oldData) return oldData;
              if (oldData?.pages) {
                return {
                  ...oldData,
                  pages: oldData.pages.map((page) => {
                    const activities = Array.isArray(page?.activities) ? page.activities : (Array.isArray(page) ? page : null);
                    if (!activities) return page;
                    const patched = activities.map(patchListEntry);
                    return Array.isArray(page) ? patched : { ...page, activities: patched };
                  }),
                };
              }
              if (Array.isArray(oldData)) return oldData.map(patchListEntry);
              // Composed discover payload: { forYou: { items }, college: { items }, ... }.
              // Its sections are plain arrays rather than pages, so without this
              // the All tab's preview strips kept a stale attendee count until
              // their next refetch.
              if (oldData && typeof oldData === 'object') {
                let touched = false;
                const next = {};
                for (const [key, value] of Object.entries(oldData)) {
                  if (Array.isArray(value?.items)) {
                    next[key] = { ...value, items: value.items.map(patchListEntry) };
                    touched = true;
                  } else {
                    next[key] = value;
                  }
                }
                return touched ? next : oldData;
              }
              return oldData;
            });
          }
          break;
        }

        case 'invitation:new':
        case 'invitation:updated': {
          queryClient.invalidateQueries({ queryKey: ['activity-pending-invitations'] });
          markNotificationListsStale(queryClient);
          queryClient.invalidateQueries({ queryKey: ['activities'] });
          break;
        }

        default:
          break;
      }
    };

    const handleDirectInvitationEvent = () => {
      queryClient.invalidateQueries({ queryKey: ['activity-pending-invitations'] });
      markNotificationListsStale(queryClient);
      queryClient.invalidateQueries({ queryKey: ['activities'] });
    };

    socket.on('domainEvent', handleDomainEvent);
    socket.on('invitation:new', handleDirectInvitationEvent);
    socket.on('invitation:updated', handleDirectInvitationEvent);

    return () => {
      socket.off('domainEvent', handleDomainEvent);
      socket.off('invitation:new', handleDirectInvitationEvent);
      socket.off('invitation:updated', handleDirectInvitationEvent);
    };
  }, [socket, queryClient, currentUser]);
}
