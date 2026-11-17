import { useCallback, memo, useEffect, useLayoutEffect, useRef, useMemo, useState } from 'react';
import useUIStore from '@stores/uiStore';
import { useInfiniteQuery, useQueryClient } from '@tanstack/react-query';
import { postsApi } from '@shared/api/apiClient';
import { createSubmissionKey } from '@shared/lib/idempotencyKey';
import { EmptyState, ErrorState, OfflineState } from '@shared/components/ui/StateViews';
import { useOnlineStatus } from '@shared/lib/networkStatus';
import VirtualFeedList from './VirtualFeedList';
import PostComposer from './composer/PostComposer';
import HomePostSkeleton from './skeletons/HomePostSkeleton';
import PullToRefresh from '@shared/components/PullToRefresh';
import styles from './Feed.module.css';
import { useAuth } from '@shared/context/AuthContext';
import { addCreatedPostToCaches } from '../utils/postCache';
import { feedFetchedThisLaunch, feedQueryOptions, refreshStaleFeedHead } from '../utils/feedQuery';
import { useViewedPosts } from '../hooks/useViewedPosts';
import {
  readSavedFeedScroll,
  saveFeedScroll,
  FEED_TOP_EVENT,
  isFeedTopRequested,
  clearFeedTopRequest,
} from '../utils/feedScrollMemory';
import VerificationGate from '@shared/components/VerificationGate/VerificationGate';
import HeaderScrollEdge from '@shared/components/ui/HeaderScrollEdge';
import HomeCommunities from '@features/communities/components/home/HomeCommunities';

/**
 * Smoothly scrolls the window to the top, then calls `done` once it is there.
 * Already at the top: at once. A scroll that never quite arrives (the user
 * grabs the page, the engine skips the smooth part) is finished after a moment.
 */
function whenScrolledToTop(done) {
  if (window.scrollY <= 2) { done(); return; }
  let finished = false;
  const finish = () => {
    if (finished) return;
    finished = true;
    window.removeEventListener('scroll', onScroll);
    clearTimeout(timer);
    done();
  };
  const onScroll = () => { if (window.scrollY <= 2) finish(); };
  const timer = setTimeout(finish, 1200);
  window.addEventListener('scroll', onScroll, { passive: true });
  window.scrollTo({ top: 0, behavior: 'smooth' });
}

function Feed({ onPostClick, onCommentClick }) {
  const { currentUser } = useAuth();
  const searchQuery = useUIStore(state => state.searchQuery);
  const queryClient = useQueryClient();
  // One idempotency key per post, kept across "tap Post again" after an error,
  // so a retry of a post whose response was lost cannot publish it twice.
  const [postKey] = useState(createSubmissionKey);

  const {
    data,
    fetchNextPage,
    hasNextPage,
    isFetchingNextPage,
    isFetching,
    isLoading,
    isError,
    refetch,
  } = useInfiniteQuery(feedQueryOptions(searchQuery, currentUser?.id));

  // The feed changes only when the person asks for it — a pull, or the logo —
  // or as part of opening the app: the first network load of each launch.
  // Nothing else reorders it: not coming back to the app, not the network
  // returning after the phone slept, not coming back to Home from another
  // page. The feed is ranked, so every refetch is a new order, and each of
  // those used to reshuffle the posts under someone who had not refreshed.
  // (Before the first load of a launch, Home is showing the saved copy from
  // the last session; fetching the real one then is the app loading.)
  const userId = currentUser?.id;
  // Arrived from the logo on another page: start at the top with the newest
  // posts instead of restoring the old position. Read once, on mount.
  const [arrivedForTop] = useState(() => !searchQuery && isFeedTopRequested());
  // Filled by the app's PullToRefresh: runs a refresh with its indicator, as
  // if pulled. Null on the website, which has no pull-to-refresh.
  const refreshTriggerRef = useRef(null);
  useEffect(() => {
    const key = feedQueryOptions(searchQuery, userId).queryKey;
    // The logo's refresh: the first page only, in place — the posts on screen
    // stay until the new ones land, so nothing flashes to a skeleton.
    const headRefresh = () =>
      refreshStaleFeedHead(queryClient, key, { scrollY: 0, force: true }) ?? Promise.resolve();
    // Shown like a pull-to-refresh in the app, so a tap visibly reloads.
    const visibleHeadRefresh = () => {
      const trigger = refreshTriggerRef.current;
      return trigger ? trigger(headRefresh) : headRefresh();
    };
    // Fire-and-forget: a failed head refresh leaves the cached list on screen.
    if (arrivedForTop) {
      clearFeedTopRequest();
      void visibleHeadRefresh();
    } else if (!feedFetchedThisLaunch()) {
      // The launch's load, over the saved copy. The position about to be
      // restored decides, not the current scroll, which the route has reset.
      void refreshStaleFeedHead(queryClient, key, { scrollY: readSavedFeedScroll() });
    }
    // The logo tapped while Home is already showing: back to the top and
    // fetch the newest first page.
    const handleFeedTop = () => {
      if (searchQuery) return;
      clearFeedTopRequest();
      // Glide to the top first, then refresh there: the indicator belongs at
      // the top of the feed, and new posts landing mid-scroll would jolt it.
      whenScrolledToTop(() => { void visibleHeadRefresh(); });
    };
    window.addEventListener(FEED_TOP_EVENT, handleFeedTop);
    return () => {
      window.removeEventListener(FEED_TOP_EVENT, handleFeedTop);
    };
  // `arrivedForTop` is fixed at mount, so listing it never re-runs this.
  }, [queryClient, searchQuery, userId, arrivedForTop]);

  // Flatten the pages of posts into a single deduped array with stable reference
  const allPosts = useMemo(() => {
    if (!data?.pages) return [];
    const seen = new Set();
    const result = [];
    for (const page of data.pages) {
      const list = page.posts || page.items || [];
      for (const item of list) {
        if (item?.id && !seen.has(item.id)) {
          seen.add(item.id);
          result.push(item);
        }
      }
    }
    return result;
  }, [data?.pages]);

  const loadMoreRef = useRef(null);
  const online = useOnlineStatus();

  // Not while the first page is being refreshed (fetching, but not a next
  // page): fetchNextPage cancels a refetch in flight, so it would drop that
  // refresh and fetch page two from the old page one's cursor.
  const isRefreshingHead = isFetching && !isFetchingNextPage;
  useEffect(() => {
    if (!hasNextPage || isLoading || isFetchingNextPage || isRefreshingHead) return;
    const observer = new IntersectionObserver(
      (entries) => {
        if (entries[0].isIntersecting) {
          fetchNextPage();
        }
      },
      { threshold: 0.05, rootMargin: '400px' }
    );
    if (loadMoreRef.current) {
      observer.observe(loadMoreRef.current);
    }
    return () => observer.disconnect();
  }, [hasNextPage, isLoading, isFetchingNextPage, isRefreshingHead, fetchNextPage]);

  // Restore the scroll position when arriving back on Home.
  //
  // Once per visit, and before paint. It used to run in a passive effect keyed
  // on `[isLoading, hasPosts]`, which has two faults: it painted a frame at the
  // wrong position first (the snap on going back), and it re-ran every time
  // loading flipped. A pull-to-refresh resets the query, the skeletons show,
  // and any scrolling done meanwhile was saved; when the posts arrived this
  // effect fired again and threw the page to that stale position (the snap
  // after a refresh).
  const hasPosts = allPosts.length > 0;
  const restoredRef = useRef(false);
  useLayoutEffect(() => {
    if (restoredRef.current || isLoading || !hasPosts) return;
    restoredRef.current = true;
    if (arrivedForTop) {
      if (window.scrollY > 0) window.scrollTo(0, 0);
      return;
    }
    const savedY = readSavedFeedScroll();
    if (savedY > 0 && Math.abs(window.scrollY - savedY) > 1) {
      window.scrollTo(0, savedY);
    }
  }, [isLoading, hasPosts, arrivedForTop]);

  // Save scroll position on scroll.
  //
  // The write is debounced, so a tap on a post within 100ms of the last scroll
  // used to lose it: the pending write was cancelled on unmount and the page
  // came back slightly short. The pending position is flushed instead. It is
  // taken from the last scroll event rather than window.scrollY at unmount,
  // which the route change may already have reset.
  useEffect(() => {
    let timer;
    let lastY = null;
    const handleScroll = () => {
      lastY = window.scrollY;
      clearTimeout(timer);
      timer = setTimeout(() => {
        saveFeedScroll(lastY);
        lastY = null;
      }, 100);
    };
    window.addEventListener('scroll', handleScroll, { passive: true });
    return () => {
      clearTimeout(timer);
      if (lastY !== null) saveFeedScroll(lastY);
      window.removeEventListener('scroll', handleScroll);
    };
  }, []);

  const handleNewPost = useCallback(async (text, pollData, mediaDataList, mentions) => {
    if (!(pollData || text || (mediaDataList && mediaDataList.length > 0))) return;

    // Pass the VERIFIED storage keys to the backend.
    const body = {
      text,
      mediaKeys: mediaDataList?.map(m => m.mediaKey).filter(Boolean),
      mentions,
      poll: pollData || undefined,
    };
    const created = await postsApi.createPost(body, { idempotencyKey: postKey.keyFor(body) });
    postKey.done();

    // Into every cached post list at once — the home feed, the author's own
    // profile, bookmarks, the community view — rather than just ['feed'].
    addCreatedPostToCaches(queryClient, created);
  }, [queryClient, postKey]);

  // A pull asks for the newest posts WITHOUT emptying the feed first: what is
  // on screen (the loaded or the saved feed) stays until the new page lands,
  // and stays if it does not. `resetQueries` used to clear it to skeletons and
  // then wait, leaving nothing to read on a slow or failed refresh.
  const handlePullToRefresh = useCallback(() => {
    const queryKey = feedQueryOptions(searchQuery, currentUser?.id).queryKey;
    return refreshStaleFeedHead(queryClient, queryKey, { force: true })
      ?? queryClient.refetchQueries({ queryKey, exact: true }, { throwOnError: false });
  }, [queryClient, searchQuery, currentUser?.id]);

  // Back online before this launch ever reached the server: the app opened
  // offline on the saved feed, so the network returning finishes opening it —
  // fetch the newest posts, the way a pull would, keeping what is on screen
  // until they arrive. Once the feed has loaded this launch, the network
  // coming back changes nothing: on Android it "comes back" on nearly every
  // return from the background, and refreshing then reordered the feed.
  const wasOnlineRef = useRef(online);
  useEffect(() => {
    const was = wasOnlineRef.current;
    wasOnlineRef.current = online;
    if (online && !was && !feedFetchedThisLaunch()) void handlePullToRefresh();
  }, [online, handlePullToRefresh]);

  // Home only: the posts actually looked at are what the app keeps for
  // offline (shared/lib/offlineFeed; nothing listens on the website).
  const feedRootRef = useRef(null);
  useViewedPosts(feedRootRef, !searchQuery);

  return (
    <PullToRefresh onRefresh={handlePullToRefresh} triggerRef={refreshTriggerRef}>
      {/* data-bars-ignore: the status bar continues the page behind the feed,
          never a post card. With Home's header slid away the card under the
          bar was all a sample could see, and the header then slid back in
          wearing the card's colour (and the photo's, for a frame). */}
      {/* data-launch-content: the feed has decided what to show (posts, or its
          empty, error or offline state), not a skeleton. The installed app
          reports that moment to Android as the launch being fully drawn
          (mobile/launchReadiness.js); it changes nothing on the page. */}
      <div
        ref={feedRootRef}
        className={styles.feed}
        data-bars-ignore=""
        data-launch-content={isLoading ? undefined : ''}
        // Posts to read (the saved feed, offline): "You're offline" would only
        // interrupt them. See OfflineNotice and PullToRefresh.
        data-offline-quiet={hasPosts ? '' : undefined}
      >
        {/* `gap` matches `.feed`'s own, so this occupies no layout space. */}
        <HeaderScrollEdge gap="0.5rem" />

        <VerificationGate message="Verify your account to create posts.">
          <PostComposer onSubmit={handleNewPost} />
        </VerificationGate>

        <HomeCommunities />

        {isLoading && (
          <>
            <HomePostSkeleton media />
            <HomePostSkeleton />
            <HomePostSkeleton media />
          </>
        )}

        {/* Opened offline with nothing saved: an offline message, not the
            "quiet here" empty state a paused query would otherwise fall into. */}
        {!isLoading && !hasPosts && !online && <OfflineState />}

        {/* A failed refresh must not hide posts that are already on screen
            (the saved or previously loaded feed): the error is only for a feed
            with nothing to show. */}
        {!isLoading && isError && !hasPosts && online && (
          <ErrorState onRetry={refetch} />
        )}

        {!isLoading && !isError && online && !hasPosts && !hasNextPage && (
          <EmptyState
            title="It's quiet here..."
            message="Join communities or follow people to see their updates."
            icon={
              <svg width="48" height="48" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1" strokeLinecap="round" strokeLinejoin="round" style={{ marginBottom: '1rem', opacity: 0.5 }}>
                <path d="M12 20h9" />
                <path d="M16.5 3.5a2.121 2.121 0 0 1 3 3L7 19l-4 1 1-4L16.5 3.5z" />
              </svg>
            }
          />
        )}

        {!isLoading && hasPosts && (
          <VirtualFeedList posts={allPosts} onPostClick={onPostClick} onCommentClick={onCommentClick} />
        )}

        {/* The next page cannot load without a connection; a spinner that never
            ends would say otherwise. */}
        {!isLoading && hasPosts && hasNextPage && !online && (
          <p className={styles.offlineFoot} role="status">You're offline. Reconnect to load more.</p>
        )}

        {!isLoading && !isError && hasNextPage && online && (
          <div ref={loadMoreRef} style={{ padding: '1.5rem', display: 'flex', justifyContent: 'center' }}>
            <div className="spinner" aria-label="Loading more posts" />
          </div>
        )}
      </div>
    </PullToRefresh>
  );
}

export default memo(Feed);
